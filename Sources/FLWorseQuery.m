// worse_query fallback for LiveContainer / App Group builds.
// Based on forcequitOS/worse_query (Taj C, GPL-3.0-or-later) and the
// LiveContainer-aware App Group selection from kolbicz/WQFiles.

#import "FLWorseQuery.h"
#import <dlfcn.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <unistd.h>
#import <xpc/xpc.h>

typedef void *(*fl_cq_create_fn)(void);
typedef void (*fl_cq_u64_fn)(void *, uint64_t);
typedef void (*fl_cq_ids_fn)(void *, xpc_object_t);
typedef void *(*fl_cq_result_fn)(void *);
typedef void (*fl_cq_free_fn)(void *);
typedef char *(*fl_cq_token_fn)(void *);
typedef const char *(*fl_co_path_fn)(void *);
typedef int64_t (*fl_sb_consume_fn)(const char *);
typedef int (*fl_sb_release_fn)(int64_t);

typedef struct __SecTask *FLSecTaskRef;
extern FLSecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(FLSecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

static NSString *gFLWorseQueryStatus = @"not probed yet";

NSString *fl_worse_query_status(void)
{
    return gFLWorseQueryStatus ?: @"not probed yet";
}

static void fl_set_status(NSString *text)
{
    gFLWorseQueryStatus = [text copy] ?: @"unknown";
}

static NSString *fl_canonical(NSString *path)
{
    NSString *p = (path ?: @"").stringByStandardizingPath;
    if ([p hasPrefix:@"/var/"]) p = [@"/private" stringByAppendingString:p];
    return p;
}

NSArray<NSString *> *fl_app_groups(void)
{
    NSMutableArray<NSString *> *groups = [NSMutableArray array];
    FLSecTaskRef task = SecTaskCreateFromSelf(kCFAllocatorDefault);
    if (!task) return groups;
    CFTypeRef value = SecTaskCopyValueForEntitlement(task, CFSTR("com.apple.security.application-groups"), NULL);
    if (value) {
        if (CFGetTypeID(value) == CFArrayGetTypeID()) {
            NSArray *array = (__bridge NSArray *)value;
            for (id item in array) {
                if ([item isKindOfClass:NSString.class]) [groups addObject:item];
            }
        }
        CFRelease(value);
    }
    CFRelease((CFTypeRef)task);
    return groups;
}

static NSString *fl_covered_path_from_token(const char *token)
{
    if (!token) return nil;
    NSString *text = [NSString stringWithUTF8String:token];
    if (!text.length) return nil;
    NSRange last = [text rangeOfString:@";" options:NSBackwardsSearch];
    if (last.location == NSNotFound) return nil;
    return [text substringFromIndex:NSMaxRange(last)];
}

// Returns a malloc'd sandbox token for `group` (part Library/Caches) or NULL.
static char *fl_copy_token(NSString *group, BOOL alt_flags, NSString **out_covered)
{
    if (out_covered) *out_covered = nil;
    void *mgr = dlopen("/usr/lib/system/libsystem_containermanager.dylib", RTLD_NOW | RTLD_LOCAL);
    if (!mgr) return NULL;

    fl_cq_create_fn create = (fl_cq_create_fn)dlsym(mgr, "container_query_create");
    fl_cq_u64_fn set_class = (fl_cq_u64_fn)dlsym(mgr, "container_query_set_class");
    fl_cq_ids_fn set_groups = (fl_cq_ids_fn)dlsym(mgr, "container_query_set_group_identifiers");
    fl_cq_u64_fn set_flags = (fl_cq_u64_fn)dlsym(mgr, "container_query_operation_set_flags");
    fl_cq_u64_fn set_part = (fl_cq_u64_fn)dlsym(mgr, "container_query_operation_set_part");
    fl_cq_result_fn single = (fl_cq_result_fn)dlsym(mgr, "container_query_get_single_result");
    fl_cq_free_fn free_query = (fl_cq_free_fn)dlsym(mgr, "container_query_free");
    fl_cq_token_fn copy_token = (fl_cq_token_fn)dlsym(mgr, "container_copy_sandbox_token");
    fl_co_path_fn result_path = (fl_co_path_fn)dlsym(mgr, "container_object_get_path");

    if (!create || !set_class || !set_groups || !set_flags || !set_part ||
        !single || !free_query || !copy_token) {
        dlclose(mgr);
        return NULL;
    }

    void *query = create();
    if (!query) {
        dlclose(mgr);
        return NULL;
    }

    char *token = NULL;
    @try {
        set_class(query, 7);  // app group container
        xpc_object_t ident = xpc_string_create(group.UTF8String);
        set_groups(query, ident);
        set_part(query, 3);   // Library/Caches
        set_flags(query, alt_flags ? 0x0000000800000000ULL : 0x0000008000000000ULL);
        void *result = single(query);
        if (result) {
            token = copy_token(result);
            if (out_covered && result_path) {
                const char *path = result_path(result);
                if (path && path[0]) {
                    NSString *p = [NSString stringWithUTF8String:path];
                    if (p.length) *out_covered = p;
                }
            }
        }
    } @finally {
        free_query(query);
    }
    dlclose(mgr);

    if (token && out_covered) {
        NSString *covered = fl_covered_path_from_token(token);
        if (covered.length) *out_covered = covered;
    }
    return token;
}

static BOOL fl_path_exists(NSString *path)
{
    struct stat st;
    return lstat(path.fileSystemRepresentation, &st) == 0;
}

static void fl_release_handle(int64_t handle)
{
    if (handle < 0) return;
    fl_sb_release_fn release_fn = (fl_sb_release_fn)dlsym(RTLD_DEFAULT, "sandbox_extension_release");
    if (release_fn) release_fn(handle);
}

// Swaps root/Library/Caches for a symlink to `target`, asks for a token on
// `group`, consumes it, checks that `target` opens, then restores Caches.
static int64_t fl_try_swap(NSString *group, NSString *root, NSString *target, NSString **out_reason)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *library = [root stringByAppendingPathComponent:@"Library"];
    NSString *caches = [library stringByAppendingPathComponent:@"Caches"];
    NSString *backup = [library stringByAppendingPathComponent:@"Caches.flwq.bak"];

    NSError *error = nil;
    if (![fm createDirectoryAtPath:library withIntermediateDirectories:YES attributes:nil error:&error]) {
        if (out_reason) *out_reason = [NSString stringWithFormat:@"create Library failed: %@", error.localizedDescription];
        return -12;
    }

    if (fl_path_exists(backup)) {
        if (out_reason) *out_reason = [NSString stringWithFormat:@"stale backup %@", backup];
        return -12;
    }

    BOOL had_caches = fl_path_exists(caches);
    if (had_caches && ![fm moveItemAtPath:caches toPath:backup error:&error]) {
        if (out_reason) *out_reason = [NSString stringWithFormat:@"move Caches aside failed: %@", error.localizedDescription];
        return -12;
    }

    if (![fm createSymbolicLinkAtPath:caches withDestinationPath:target error:&error]) {
        if (had_caches) [fm moveItemAtPath:backup toPath:caches error:nil];
        if (out_reason) *out_reason = [NSString stringWithFormat:@"symlink failed: %@", error.localizedDescription];
        return -12;
    }

    fl_sb_consume_fn consume_fn = (fl_sb_consume_fn)dlsym(RTLD_DEFAULT, "sandbox_extension_consume");
    int64_t handle = -11;
    NSString *last_reason = @"no token";

    for (int alt = 0; alt < 2 && handle < 0; alt++) {
        char *token = fl_copy_token(group, alt == 1, NULL);
        if (!token) {
            last_reason = [NSString stringWithFormat:@"flags[%d]: query or token failed", alt];
            continue;
        }
        if (!consume_fn) {
            free(token);
            last_reason = @"sandbox_extension_consume unavailable";
            break;
        }
        int64_t h = consume_fn(token);
        free(token);
        if (h < 0) {
            last_reason = [NSString stringWithFormat:@"flags[%d]: consume failed (%lld)", alt, (long long)h];
            continue;
        }
        int fd = open(target.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        if (fd >= 0) {
            close(fd);
            handle = h;
        } else {
            last_reason = [NSString stringWithFormat:@"flags[%d]: token opened nothing for target (errno %d)", alt, errno];
            fl_release_handle(h);
        }
    }

    [fm removeItemAtPath:caches error:nil];
    if (had_caches) {
        NSError *restoreError = nil;
        if (![fm moveItemAtPath:backup toPath:caches error:&restoreError]) {
            last_reason = [last_reason stringByAppendingFormat:@"; WARNING restore Caches failed: %@", restoreError.localizedDescription];
        }
    }

    if (handle < 0 && out_reason) *out_reason = last_reason;
    return handle;
}

int64_t fl_worse_query_grant(NSString *targetPath)
{
    NSString *target = fl_canonical(targetPath);
    struct stat st;
    if (lstat(target.fileSystemRepresentation, &st) != 0) {
        fl_set_status([NSString stringWithFormat:@"target missing: %@", target]);
        return -255;
    }

    NSArray<NSString *> *groups = fl_app_groups();
    if (!groups.count) {
        fl_set_status(@"no App Group entitlement (needs AltStore/SideStore/LiveContainer signing with an App Group)");
        return -10;
    }

    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray<NSDictionary *> *attempts = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];

    for (NSString *group in groups) {
        NSString *fmRoot = [fm containerURLForSecurityApplicationGroupIdentifier:group].path;
        NSString *tokenRoot = nil;

        for (int alt = 0; alt < 2 && !tokenRoot; alt++) {
            NSString *covered = nil;
            char *tok = fl_copy_token(group, alt == 1, &covered);
            if (tok) free(tok);
            if ([covered hasSuffix:@"/Library/Caches"]) {
                NSString *r = [[covered stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
                if (r.length) tokenRoot = fl_canonical(r);
            }
        }

        // Prefer the folder that matches NSFileManager (the group LiveContainer
        // uses for real); otherwise still try the token's real folder first.
        BOOL fmIsReal = fmRoot.length && tokenRoot.length &&
                        [fl_canonical(fmRoot) isEqualToString:tokenRoot];
        NSMutableArray<NSString *> *roots = [NSMutableArray array];
        if (fmIsReal) [roots addObject:fl_canonical(fmRoot)];
        if (tokenRoot.length) [roots addObject:tokenRoot];
        if (fmRoot.length) [roots addObject:fl_canonical(fmRoot)];

        NSMutableArray<NSString *> *uniqueRoots = [NSMutableArray array];
        for (NSString *root in roots) {
            if (![uniqueRoots containsObject:root]) [uniqueRoots addObject:root];
        }
        for (NSString *root in uniqueRoots) {
            NSString *key = [NSString stringWithFormat:@"%@|%@", group, root];
            if ([seen containsObject:key]) continue;
            [seen addObject:key];
            [attempts addObject:@{ @"group": group, @"root": root, @"preferred": @(fmIsReal) }];
        }
    }

    // Preferred (real App Group) attempts first.
    [attempts sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        BOOL pa = [a[@"preferred"] boolValue];
        BOOL pb = [b[@"preferred"] boolValue];
        if (pa == pb) return NSOrderedSame;
        return pa ? NSOrderedAscending : NSOrderedDescending;
    }];

    NSString *lastReason = @"no usable App Group";
    NSInteger tried = 0;
    for (NSDictionary *attempt in attempts) {
        tried++;
        NSString *group = attempt[@"group"];
        NSString *root = attempt[@"root"];
        NSString *reason = nil;
        int64_t handle = fl_try_swap(group, root, target, &reason);
        if (handle >= 0) {
            fl_set_status([NSString stringWithFormat:@"granted %@ via %@ (%@)", target, group, root.lastPathComponent]);
            return handle;
        }
        lastReason = [NSString stringWithFormat:@"%@ → %@: %@", group, root.lastPathComponent, reason ?: @"failed"];
    }

    fl_set_status([NSString stringWithFormat:@"tried %ld App Group candidate(s); last %@", (long)tried, lastReason]);
    return -11;
}

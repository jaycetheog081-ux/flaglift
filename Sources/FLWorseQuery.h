#ifndef FLWorseQuery_h
#define FLWorseQuery_h

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// App Group identifiers present in this process's code signature.
NSArray<NSString *> *fl_app_groups(void);

/// Grant a sandbox extension for an absolute /private/var path using
/// worse_query (App Group Library/Caches symlink -> containermanagerd token).
/// Returns a consumed sandbox-extension handle >= 0 on success, or a negative
/// code: -10 no App Group entitlement, -11 query/token unavailable,
/// -12 symlink/extension setup failed, -255 target missing.
int64_t fl_worse_query_grant(NSString *target);

/// Human-readable reason for the last fl_worse_query_grant failure.
NSString *fl_worse_query_status(void);

NS_ASSUME_NONNULL_END

#endif /* FLWorseQuery_h */

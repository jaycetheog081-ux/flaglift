// Bridges WQ Files' wq_log into HotSlop's Log tab.
#import "WQAccess.h"
#import "WQLocalization.h"
#import <Foundation/Foundation.h>

extern void hotslop_log(const char *message);

void wq_log(NSString *format, ...)
{
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[hotd0g] %@", line);
    if (hotslop_log) {
        hotslop_log(line.UTF8String);
    }
}

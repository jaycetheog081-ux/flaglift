// Bridges WQ Files' wq_log into FlagLift's Log tab.
#import "WQAccess.h"
#import "WQLocalization.h"
#import <Foundation/Foundation.h>

extern void flaglift_log(const char *message);

void wq_log(NSString *format, ...)
{
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[hotd0g] %@", line);
    if (flaglift_log) {
        flaglift_log(line.UTF8String);
    }
}

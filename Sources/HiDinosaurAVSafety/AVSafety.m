#import "AVSafety.h"

NSString *_Nullable AVSafetyPerform(void (^block)(void)) {
    @try {
        block();
    } @catch (NSException *exception) {
        NSString *reason = exception.reason ?: @"";
        return [NSString stringWithFormat:@"%@: %@", exception.name, reason];
    }
    return nil;
}

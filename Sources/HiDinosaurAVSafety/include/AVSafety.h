#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs `block` and converts any Objective-C exception it raises into a returned string.
///
/// Swift cannot catch Objective-C exceptions, so an `NSException` raised inside a Swift
/// closure — for example by AVFoundation when an `AVCaptureConnection` property is set
/// while the connection is not in a state that allows it — unwinds straight through the
/// run loop and terminates the process with `SIGTRAP`. Wrapping such calls in
/// `AVSafetyPerform` turns a hard crash into a diagnosable failure message.
///
/// - Returns: `nil` when `block` completed normally, otherwise a description of the
///            exception (`name: reason`).
FOUNDATION_EXPORT NSString *_Nullable AVSafetyPerform(void (^block)(void));

NS_ASSUME_NONNULL_END

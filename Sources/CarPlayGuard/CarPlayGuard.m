#import "CarPlayGuard.h"

#if TARGET_OS_IOS && !TARGET_OS_MACCATALYST

BOOL BWPushTemplate(CPInterfaceController *controller, CPTemplate *content, BOOL animated, void (^completion)(BOOL)) {
    @try {
        [controller pushTemplate:content animated:animated completion:^(BOOL success, NSError *error) {
            completion(success);
        }];
        return YES;
    } @catch (NSException *exception) {
        NSLog(@"CarPlay refused to push %@: %@", content.class, exception.reason);
        return NO;
    }
}

BOOL BWPresentTemplate(CPInterfaceController *controller, CPTemplate *content, void (^completion)(BOOL)) {
    @try {
        [controller presentTemplate:content animated:YES completion:^(BOOL success, NSError *error) {
            completion(success);
        }];
        return YES;
    } @catch (NSException *exception) {
        NSLog(@"CarPlay refused to present %@: %@", content.class, exception.reason);
        return NO;
    }
}

#endif

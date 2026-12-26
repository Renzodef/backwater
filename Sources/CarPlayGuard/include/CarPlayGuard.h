#import <Foundation/Foundation.h>
#import <TargetConditionals.h>

#if TARGET_OS_IOS && !TARGET_OS_MACCATALYST
#import <CarPlay/CarPlay.h>

NS_ASSUME_NONNULL_BEGIN

/// CarPlay raises an exception when an app shows a template that its app type may not use, and the
/// allowed set depends on the iOS version. Swift cannot catch it, so these two calls do.
/// They return NO, without calling `completion`, when CarPlay refuses the template.
FOUNDATION_EXPORT BOOL BWPushTemplate(CPInterfaceController *controller, CPTemplate *content, BOOL animated,
                                      void (^completion)(BOOL shown)) NS_SWIFT_UI_ACTOR;
FOUNDATION_EXPORT BOOL BWPresentTemplate(CPInterfaceController *controller, CPTemplate *content,
                                         void (^completion)(BOOL shown)) NS_SWIFT_UI_ACTOR;

NS_ASSUME_NONNULL_END
#endif

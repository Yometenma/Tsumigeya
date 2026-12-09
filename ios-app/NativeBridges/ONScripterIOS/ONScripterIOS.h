#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface ONScripterHostViewController : UIViewController

- (instancetype)initWithGameDirectory:(NSURL *)gameDirectory
                               onExit:(void (^)(void))onExit
    NS_SWIFT_NAME(init(gameDirectory:onExit:));

@end

NS_ASSUME_NONNULL_END

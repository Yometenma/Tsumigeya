#import "Krkrsdl2IOS.h"
#import <SDL.h>

#include <string>
#include <unistd.h>

extern "C" int krkrsdl2_ios_entry(int argc, char *argv[]);

@interface Krkrsdl2HostViewController ()
@property (nonatomic, strong) NSURL *gameDirectory;
@property (nonatomic, copy) void (^onExitHandler)(void);
@property (nonatomic, assign) BOOL started;
@property (nonatomic, strong) UILabel *statusLabel;
@end

@implementation Krkrsdl2HostViewController

- (instancetype)initWithGameDirectory:(NSURL *)gameDirectory
                               onExit:(void (^)(void))onExit {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _gameDirectory = gameDirectory;
        _onExitHandler = [onExit copy];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;

    UILabel *label = [[UILabel alloc] init];
    label.textColor = UIColor.whiteColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    label.text = @"Loading KiriKiri (krkrsdl2)…";
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:label];
    self.statusLabel = label;

    UIButton *closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [closeButton setTitle:@"退出" forState:UIControlStateNormal];
    closeButton.tintColor = UIColor.whiteColor;
    closeButton.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.75];
    closeButton.layer.cornerRadius = 14;
    closeButton.contentEdgeInsets = UIEdgeInsetsMake(6, 14, 6, 14);
    closeButton.translatesAutoresizingMaskIntoConstraints = NO;
    [closeButton addTarget:self action:@selector(handleCloseTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:closeButton];

    [NSLayoutConstraint activateConstraints:@[
        [label.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:24],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-24],
        [closeButton.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12],
        [closeButton.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-16],
    ]];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.started) return;
    self.started = YES;

    dispatch_async(dispatch_get_main_queue(), ^{
        [self launchEngine];
    });
}

- (void)handleCloseTapped {
    SDL_Event ev;
    SDL_zero(ev);
    ev.type = SDL_QUIT;
    SDL_PushEvent(&ev);
}

- (void)launchEngine {
    const char *dirPath = self.gameDirectory.fileSystemRepresentation;
    if (!dirPath || chdir(dirPath) != 0) {
        self.statusLabel.text = @"无法切换至吉里吉里游戏目录。";
        return;
    }

    std::string arg0 = "krkrsdl2";
    std::string arg1 = dirPath;
    char *argv[] = { arg0.data(), arg1.data(), nullptr };
    krkrsdl2_ios_entry(2, argv);

    if (self.onExitHandler) {
        self.onExitHandler();
    }
}

@end

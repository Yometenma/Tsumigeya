#import "ONScripterIOS.h"
#import <SDL.h>

#include "ONScripter.h"
#include "gbk2utf16.h"
#include "sjis2utf16.h"
#include <string>
#include <unistd.h>

ONScripter ons;
Coding2UTF16 *coding2utf16 = NULL;
std::string g_stdoutpath = "stdout.txt";
std::string g_stderrpath = "stderr.txt";

@interface ONScripterHostViewController ()
@property (nonatomic, strong) NSURL *gameDirectory;
@property (nonatomic, copy) void (^onExitHandler)(void);
@property (nonatomic, assign) BOOL started;
@property (nonatomic, strong) UILabel *statusLabel;
@end

@implementation ONScripterHostViewController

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
    label.text = @"Loading ONScripter…";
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
    if (self.onExitHandler) {
        self.onExitHandler();
    }
}

- (void)launchEngine {
    NSString *dirPath = self.gameDirectory.path;
    if (dirPath.length == 0) {
        self.statusLabel.text = @"Invalid game directory.";
        return;
    }

    chdir(dirPath.UTF8String);

    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL hasUTF = [fm fileExistsAtPath:[dirPath stringByAppendingPathComponent:@"0.utf"]]
               || [fm fileExistsAtPath:[dirPath stringByAppendingPathComponent:@"nscript.dat"]];

    if (coding2utf16 != NULL) {
        delete coding2utf16;
        coding2utf16 = NULL;
    }
    if (hasUTF) {
        coding2utf16 = new GBK2UTF16();
        coding2utf16->force_utf8 = true;
    } else {
        coding2utf16 = new SJIS2UTF16();
    }

    ons.setArchivePath(dirPath.UTF8String);
    ons.setSaveDir(dirPath.UTF8String);
    ons.setFullscreenMode(1);

    if (ons.openScript() != 0) {
        self.statusLabel.text = @"Failed to open ONScripter script (0.txt / nscript.dat).";
        return;
    }
    if (ons.init() != 0) {
        self.statusLabel.text = @"Failed to initialize ONScripter engine.";
        return;
    }

    self.statusLabel.hidden = YES;
    ons.executeLabel();

    if (self.onExitHandler) {
        self.onExitHandler();
    }
}

@end

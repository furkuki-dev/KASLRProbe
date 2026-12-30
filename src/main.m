#import <UIKit/UIKit.h>
#import <sys/sysctl.h>

#import "grabkernel.h"
#import "kaslr_slide.h"

static NSString *SystemValue(const char *name) {
    size_t size = 0;
    if (sysctlbyname(name, NULL, &size, NULL, 0) != 0 || size < 2) return @"?";

    NSMutableData *data = [NSMutableData dataWithLength:size];
    if (sysctlbyname(name, data.mutableBytes, &size, NULL, 0) != 0) return @"?";
    NSString *value = [NSString stringWithUTF8String:data.bytes];
    return value ?: @"?";
}

@interface KASLRProbeViewController : UIViewController
@property(nonatomic, strong) UITextView *output;
@property(nonatomic, strong) UIButton *runButton;
@property(nonatomic) dispatch_queue_t worker;
@property(nonatomic) BOOL running;
- (void)append:(NSString *)line;
@end

static void ResolverLog(void *context, const char *message) {
    if (!context || !message) return;
    KASLRProbeViewController *controller = (__bridge KASLRProbeViewController *)context;
    [controller append:[NSString stringWithUTF8String:message]];
}

@implementation KASLRProbeViewController

- (NSString *)headerText {
    return [NSString stringWithFormat:
        @"KASLR Probe\n%@ / %@\n\n"
         "Resolves the current boot slide using Terminus's exact-build resolver.\n"
         "No kernel read/write API is started by this app. Keep it open while it runs.\n",
        SystemValue("hw.machine"), SystemValue("kern.osversion")];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.worker = dispatch_queue_create("KASLRProbe.worker", DISPATCH_QUEUE_SERIAL);

    self.output = [UITextView new];
    self.output.translatesAutoresizingMaskIntoConstraints = NO;
    self.output.backgroundColor = UIColor.blackColor;
    self.output.textColor = UIColor.whiteColor;
    self.output.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    self.output.editable = NO;
    self.output.alwaysBounceVertical = YES;
    self.output.text = self.headerText;

    self.runButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.runButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.runButton.backgroundColor = UIColor.whiteColor;
    self.runButton.tintColor = UIColor.blackColor;
    self.runButton.titleLabel.font = [UIFont monospacedSystemFontOfSize:14
                                                                 weight:UIFontWeightSemibold];
    [self.runButton setTitle:@"RESOLVE KASLR" forState:UIControlStateNormal];
    [self.runButton addTarget:self action:@selector(run)
             forControlEvents:UIControlEventTouchUpInside];

    [self.view addSubview:self.output];
    [self.view addSubview:self.runButton];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.output.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [self.output.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [self.output.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [self.output.bottomAnchor constraintEqualToAnchor:self.runButton.topAnchor],
        [self.runButton.leadingAnchor constraintEqualToAnchor:self.output.leadingAnchor],
        [self.runButton.trailingAnchor constraintEqualToAnchor:self.output.trailingAnchor],
        [self.runButton.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-10],
        [self.runButton.heightAnchor constraintEqualToConstant:44],
    ]];
}

- (void)append:(NSString *)line {
    if (!line.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.output.text = [self.output.text stringByAppendingFormat:@"%@\n", line];
        [self.output scrollRangeToVisible:NSMakeRange(self.output.text.length, 0)];
    });
}

- (void)finishWithStatus:(KSLideStatus)status result:(KSLideResult)result reason:(NSString *)reason {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.running = NO;
        UIApplication.sharedApplication.idleTimerDisabled = NO;
        self.runButton.enabled = YES;
        [self.runButton setTitle:@"RESOLVE AGAIN" forState:UIControlStateNormal];
        if (status == KSLideStatusPass) {
            self.output.text = [self.output.text stringByAppendingFormat:
                @"\n== SLIDE RESOLVED ==\n"
                 "KASLR slide: 0x%llx\n"
                 "Static kernel base: 0x%llx\n"
                 "Runtime kernel base: 0x%llx\n",
                result.slide, result.staticKernelBase, result.runtimeKernelBase];
        } else {
            self.output.text = [self.output.text stringByAppendingFormat:
                @"\n== NOT RESOLVED ==\n%@\n", reason ?: @"resolver failed"];
        }
        [self.output scrollRangeToVisible:NSMakeRange(self.output.text.length, 0)];
    });
}

- (void)run {
    if (self.running) return;
    self.running = YES;
    self.runButton.enabled = NO;
    [self.runButton setTitle:@"WORKING" forState:UIControlStateNormal];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    self.output.text = self.headerText;
    [self append:@"Preparing an exact-build kernelcache."];

    dispatch_async(self.worker, ^{
        NSString *documents = NSSearchPathForDirectoriesInDomains(
            NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        NSString *machine = SystemValue("hw.machine");
        NSString *build = SystemValue("kern.osversion");
        NSString *cacheName = [NSString stringWithFormat:@"kernelcache.%@-%@", machine, build];
        NSString *cachePath = [documents stringByAppendingPathComponent:cacheName];
        NSFileManager *fm = NSFileManager.defaultManager;

        KSLideResult result = {0};
        KSLideStatus status = KSLideStatusError;
        for (NSUInteger attempt = 0; attempt < 2; ++attempt) {
            if (attempt != 0) {
                [fm removeItemAtPath:cachePath error:nil];
                [self append:@"Cached kernelcache failed identity validation; refreshing it."];
            }
            if (![fm fileExistsAtPath:cachePath]) {
                [self append:@"Downloading the current device kernelcache."];
                if (!grab_kernelcache(cachePath)) {
                    [self finishWithStatus:KSLideStatusKernelcacheUnavailable
                                    result:(KSLideResult){0}
                                    reason:@"Failed to download the current device kernelcache."];
                    return;
                }
            }
            status = kslide_resolve(
                cachePath.fileSystemRepresentation,
                documents.fileSystemRepresentation,
                600,
                ResolverLog,
                (__bridge void *)self,
                &result);
            if (status != KSLideStatusKernelcacheUnavailable || attempt != 0) break;
        }

        const char *why = kslide_last_reason();
        NSString *reason = status == KSLideStatusPass ? nil :
            [NSString stringWithUTF8String:why ?: "unknown resolver error"];
        [self finishWithStatus:status result:result reason:reason];
    });
}

@end

@interface KASLRProbeSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation KASLRProbeSceneDelegate
- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)options {
    (void)session;
    (void)options;
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [KASLRProbeViewController new];
    [self.window makeKeyAndVisible];
}
@end

@interface KASLRProbeAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation KASLRProbeAppDelegate
- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)application;
    (void)options;
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil,
            NSStringFromClass(KASLRProbeAppDelegate.class));
    }
}

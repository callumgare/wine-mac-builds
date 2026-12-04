/*
 * show-layer: shows a Core Animation context, as a host shows a view_layer.
 *
 * show-layer <context id> [width height [seconds]]
 *
 * Opens a window of width x height points (default 640x480) whose content
 * is a CALayerHost for <context id> (wmh-testhost logs it: "view_layer
 * <view> context <id>"), for <seconds> (default 30), then exits. Run it in
 * the same login session as the Wine process (a one-off LaunchAgent or a
 * Screen Slots slot), while that process is still drawing.
 *
 * Build (native): clang -fobjc-arc -o show-layer show-layer.m
 *   -framework AppKit -framework QuartzCore
 */
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

/* Core Animation's private remote layer, as winemac.drv declares it. */
@interface CALayerHost : CALayer
@property uint32_t contextId;
@end

int main(int argc, char **argv)
{
    @autoreleasepool
    {
        if (argc < 2)
        {
            fprintf(stderr, "usage: show-layer <context id> [width height [seconds]]\n");
            return 2;
        }
        uint32_t context = (uint32_t)strtoul(argv[1], NULL, 0);
        double width = argc > 3 ? atof(argv[2]) : 640, height = argc > 3 ? atof(argv[3]) : 480;
        double seconds = argc > 4 ? atof(argv[4]) : 30;

        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];

        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, width, height)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        window.title = [NSString stringWithFormat:@"show-layer %u", context];
        NSView *view = window.contentView;
        view.wantsLayer = YES;
        view.layer.backgroundColor = CGColorGetConstantColor(kCGColorWhite);

        CALayerHost *host = [CALayerHost layer];
        host.contextId = context;
        host.anchorPoint = CGPointZero;
        host.position = CGPointZero;
        /* the remote layer's bounds are the view frame's size, with its
           origin at the top left */
        host.geometryFlipped = YES;
        host.frame = view.layer.bounds;
        host.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
        [view.layer addSublayer:host];

        [window makeKeyAndOrderFront:nil];
        [app activateIgnoringOtherApps:YES];
        printf("show-layer: context %u in a %.0fx%.0f window for %.0f s\n", context, width, height, seconds);
        fflush(stdout);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            exit(0);
        });
        [app run];
    }
    return 0;
}

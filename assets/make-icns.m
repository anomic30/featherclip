// clang -fobjc-arc -framework Cocoa assets/make-icns.m -o /tmp/make-icns
// /tmp/make-icns assets/icon.png build/AppIcon.iconset assets && iconutil -c icns build/AppIcon.iconset -o assets/AppIcon.icns
// Puts full-bleed artwork on the macOS icon grid and writes every size. With a
// third argument, also writes the light symbol alone there as MenuIcon[@2x].png.
#import <Cocoa/Cocoa.h>
int main(int argc, char** argv) {
    @autoreleasepool {
        if (argc < 3) return 1;
        NSImage* art = [[NSImage alloc] initWithContentsOfFile:@(argv[1])];
        if (!art) return 1;
        [NSFileManager.defaultManager createDirectoryAtPath:@(argv[2]) withIntermediateDirectories:YES attributes:nil error:nil];
        int points[] = {16, 32, 128, 256, 512};
        for (int i = 0; i < 5; i++)
            for (int scale = 1; scale <= 2; scale++) {
                int px = points[i] * scale;
                CGFloat k = px / 1024.0;
                NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                    pixelsWide:px pixelsHigh:px bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                    colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
                NSGraphicsContext* ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
                ctx.imageInterpolation = NSImageInterpolationHigh;
                NSGraphicsContext.currentContext = ctx;
                NSRect box = NSMakeRect(100 * k, 100 * k, 824 * k, 824 * k);
                NSBezierPath* shape = [NSBezierPath bezierPathWithRoundedRect:box xRadius:185 * k yRadius:185 * k];
                [shape addClip];
                [art drawInRect:box];
                [ctx flushGraphics];
                NSString* name = [NSString stringWithFormat:@"%s/icon_%dx%d%@.png", argv[2], points[i], points[i], scale == 2 ? @"@2x" : @""];
                [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:name atomically:YES];
            }
        if (argc < 4) return 0;
        // The symbol is light on dark, so its brightness becomes the opacity.
        NSBitmapImageRep* src = [NSBitmapImageRep imageRepWithContentsOfFile:@(argv[1])];
        int n = (int)src.pixelsWide, x0 = n, y0 = n, x1 = 0, y1 = 0;
        NSBitmapImageRep* mask = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:n pixelsHigh:n bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
            colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:n * 4 bitsPerPixel:32];
        for (int y = 0; y < n; y++)
            for (int x = 0; x < n; x++) {
                CGFloat a = MIN(1, MAX(0, ([src colorAtX:x y:y].brightnessComponent - 0.2) / 0.7));
                unsigned char* px = mask.bitmapData + (y * n + x) * 4;
                px[0] = px[1] = px[2] = 0;
                px[3] = a * 255;
                if (a > 0.5) { x0 = MIN(x0, x); x1 = MAX(x1, x); y0 = MIN(y0, y); y1 = MAX(y1, y); }
            }
        NSImage* symbol = [[NSImage alloc] initWithSize:NSMakeSize(n, n)];
        [symbol addRepresentation:mask];
        for (int scale = 1; scale <= 2; scale++) {
            int px = 18 * scale;
            NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                pixelsWide:px pixelsHigh:px bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
            NSGraphicsContext* ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
            ctx.imageInterpolation = NSImageInterpolationHigh;
            NSGraphicsContext.currentContext = ctx;
            CGFloat h = y1 - y0 + 1, w = x1 - x0 + 1, dh = 17.0 * scale, dw = dh * w / h;
            [symbol drawInRect:NSMakeRect((px - dw) / 2, (px - dh) / 2, dw, dh)
                      fromRect:NSMakeRect(x0, n - 1 - y1, w, h) operation:NSCompositingOperationSourceOver fraction:1];
            [ctx flushGraphics];
            rep.size = NSMakeSize(18, 18);
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                writeToFile:[NSString stringWithFormat:@"%s/MenuIcon%s.png", argv[3], scale == 2 ? "@2x" : ""] atomically:YES];
        }
    }
}

#import "YuFreezeLensGlassView.h"
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import <QuartzCore/CAMetalLayer.h>
#import <simd/simd.h>
#import <math.h>
#import <stdlib.h>

// Material profile and weighted spectral sampling adapted from Glassify.
// Copyright © 2026 Hung Phan; Apache-2.0. See packaged Glassify-LICENSE/NOTICE.
// Modified for a frozen circular magnifier: no live backdrop, blur, or lift animation.

// All vectors are 16-byte aligned, matching the MSL struct; no shared mutable MTLBuffer.
typedef struct {
    vector_float4 screen; // width, height, center.x - screen.minX, center.y - screen.minY
    vector_float4 lens;   // local width, local height, zoom, radius (points)
    vector_float4 light;  // normalized top-left light.xy, AA width (points), reserved
    vector_float4 uvX;    // oriented display UV -> top-left CGImage texture UV
    vector_float4 uvY;
} yu_freezelens_Uniforms;
_Static_assert(sizeof(yu_freezelens_Uniforms) == 80, "MSL uniform layout mismatch");

// CI can json-decode the adjacent Objective-C literals between these markers.
// YU_FREEZELENS_MSL_BEGIN
static NSString *const yu_freezelens_MSL =
@"#include <metal_stdlib>\n"
@"using namespace metal;\n"
@"struct yu_freezelens_Uniforms {\n"
@"    float4 screen; float4 lens; float4 light; float4 uvX; float4 uvY;\n"
@"};\n"
@"struct yu_freezelens_Vertex { float4 position [[position]]; float2 uv; };\n"
@"vertex yu_freezelens_Vertex yu_freezelens_vertex(uint id [[vertex_id]]) {\n"
@"    const float2 p[3] = {float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0)};\n"
@"    yu_freezelens_Vertex out;\n"
@"    out.position = float4(p[id], 0.0, 1.0);\n"
@"    out.uv = float2((p[id].x + 1.0) * 0.5, (1.0 - p[id].y) * 0.5);\n"
@"    return out;\n"
@"}\n"
@"float3 yu_freezelens_linear(float3 value) {\n"
@"    value = max(value, float3(0.0));\n"
@"    return select(value / 12.92, pow((value + 0.055) / 1.055, float3(2.4)), value > float3(0.04045));\n"
@"}\n"
@"float3 yu_freezelens_encoded(float3 value) {\n"
@"    value = max(value, float3(0.0));\n"
@"    return select(value * 12.92, 1.055 * pow(value, float3(1.0 / 2.4)) - 0.055, value > float3(0.0031308));\n"
@"}\n"
@"float4 yu_freezelens_sample(texture2d<float> image, float2 uv,\n"
@"                            constant yu_freezelens_Uniforms &u) {\n"
@"    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);\n"
@"    float2 raw = float2(dot(u.uvX.xy, uv) + u.uvX.z, dot(u.uvY.xy, uv) + u.uvY.z);\n"
@"    float4 encoded = image.sample(s, raw, level(0.0));\n"
@"    return float4(yu_freezelens_linear(encoded.rgb / max(encoded.a, 0.0001)) * encoded.a, encoded.a);\n"
@"}\n"
@"fragment float4 yu_freezelens_fragment(yu_freezelens_Vertex in [[stage_in]],\n"
@"    texture2d<float> image [[texture(0)]],\n"
@"    constant yu_freezelens_Uniforms &u [[buffer(0)]]) {\n"
@"    float2 q = (in.uv - 0.5) * u.lens.xy;\n"
@"    float r = length(q);\n"
@"    float R = u.lens.w;\n"
@"    float aa = max(u.light.z, 0.5 * length(float2(dfdx(r), dfdy(r))));\n"
@"    float coverage = 1.0 - smoothstep(max(0.0, R - aa), R, r);\n"
@"    if (coverage <= 0.0) return float4(0.0);\n"
@"    float rho = r / R;\n"
@"    float2 n = q / max(r, 0.0001);\n"
@"    // Glassify's signed-distance lens profile, softened to prevent radial folding.\n"
@"    // The original profile uses an abrupt edge; smooth depth makes a gentle bevel.\n"
@"    float depth = smoothstep(0.0, 0.24 * R, max(R - r, 0.0));\n"
@"    float annulus = 1.0 - sqrt(max((2.0 - depth) * depth, 0.0));\n"
@"    float bulge = min(7.5, 0.065 * R) * annulus;\n"
@"    float2 bent = q - n * bulge;\n"
@"    // Exactly the host's ScaleToFill formula, including nonzero bounds origin.\n"
@"    float2 uv = (u.screen.zw + bent / u.lens.z) / u.screen.xy;\n"
@"    float4 c = yu_freezelens_sample(image, uv, u);\n"
@"    float3 rgb = c.rgb;\n"
@"    // Glassify liquid-lens foreground: seven weighted wavelength samples.\n"
@"    // A rotated normal yields local chromatic fringes on text/lines, not a rainbow border.\n"
@"    float dispersion = 4.0 * smoothstep(0.82, 0.99, rho);\n"
@"    if (dispersion > 0.001) {\n"
@"        const float ca = 0.9659258, sa = -0.2588190;\n"
@"        float2 spectralNormal = float2(n.y * ca + n.x * sa, n.x * ca - n.y * sa);\n"
@"        float2 delta = spectralNormal * dispersion / (u.lens.z * u.screen.xy);\n"
@"        float3 spectrum = float3(0.0, c.g, 0.0);\n"
@"        for (int i = 1; i <= 3; ++i) {\n"
@"            float w = float(i) / 3.0;\n"
@"            float4 plus = yu_freezelens_sample(image, uv + w * delta, u);\n"
@"            float4 minus = yu_freezelens_sample(image, uv - w * delta, u);\n"
@"            // Known sRGB premultiplied upload; keep the center sample's alpha.\n"
@"            float3 p = plus.rgb * c.a / max(plus.a, 0.0001);\n"
@"            float3 m = minus.rgb * c.a / max(minus.a, 0.0001);\n"
@"            spectrum.r += w * p.r;\n"
@"            spectrum.g += (1.0 - w) * (p.g + m.g);\n"
@"            spectrum.b += w * m.b;\n"
@"        }\n"
@"        rgb = spectrum / float3(2.0, 3.0, 2.0);\n"
@"    }\n"
@"    float facing = dot(n, u.light.xy);\n"
@"    float lit = max(facing, 0.0);\n"
@"    float back = max(-facing, 0.0);\n"
@"    float fresnel = pow(smoothstep(0.82, 1.0, rho), 2.5);\n"
@"    float rim = exp(-pow((rho - 0.980) / 0.012, 2.0));\n"
@"    float shade = annulus * (0.006 + 0.022 * back * back) * (1.0 - 0.35 * rim);\n"
@"    float specular = pow(lit, 7.0) * (0.008 * fresnel + 0.045 * rim);\n"
@"    specular += 0.005 * pow(back, 4.0) * fresnel;\n"
@"    rgb *= 1.0 - shade;\n"
@"    rgb = mix(rgb, float3(0.96, 0.985, 1.0) * c.a, specular);\n"
@"    // Subtle spectral environment reflection survives on dark flat content.\n"
@"    // Only the two directional light lobes reflect: no full-circle color stroke.\n"
@"    float filmBand = exp(-pow((rho - 0.968) / 0.024, 2.0));\n"
@"    float film = 0.024 * filmBand * pow(abs(facing), 6.0);\n"
@"    float phase = 4.4 * facing + 30.0 * (rho - 0.968);\n"
@"    float3 filmColor = 0.5 + 0.5 * cos(phase + float3(0.0, 2.094395, 4.188790));\n"
@"    rgb = mix(rgb, filmColor * c.a, film);\n"
@"    // UNORM texture/target: exactly one explicit decode and one encode, premultiplied AA.\n"
@"    float3 outputRGB = yu_freezelens_encoded(rgb / max(c.a, 0.0001)) * c.a;\n"
@"    return float4(outputRGB * coverage, c.a * coverage);\n"
@"}\n";
// YU_FREEZELENS_MSL_END

// YU_FREEZELENS_NORMALIZE_BEGIN
// A single bounded conversion of the immutable CGImage, NOT another screen capture.
// This owns CoreGraphics' allocation until texture upload completes. No per-gesture bitmap.
static CGContextRef yu_freezelens_CreateSnapshotContext(CGImageRef image) {
    if (!image) return NULL;
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    if (!width || !height || width > 8192 || height > 8192 ||
        width > 16777216 / height) return NULL; // <=64 MiB normalized pixels, no overflow.
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!space) return NULL;
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (!context) return NULL;
    CGContextSetBlendMode(context, kCGBlendModeCopy);
    CGContextSetInterpolationQuality(context, kCGInterpolationNone);
    // CGImage -> default bitmap CTM preserves raw top-left storage; UIImage orientation
    // remains a separate UV mapping below. Do not apply UIKit's second Y flip here.
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
    return context;
}

// A second image underneath is the renderer's failure fallback. Only truly opaque
// samples can cover it without double-compositing alpha; inspect pixels, not CGImage flags.
static bool yu_freezelens_IsOpaqueSnapshotContext(CGContextRef context) {
    if (!context) return false;
    const uint8_t *data = CGBitmapContextGetData(context);
    size_t width = CGBitmapContextGetWidth(context), height = CGBitmapContextGetHeight(context);
    size_t row = CGBitmapContextGetBytesPerRow(context);
    if (!data || !width || !height || width > 8192 || height > 8192 || row < width * 4) return false;
    for (size_t y = 0; y < height; ++y)
        for (size_t x = 0; x < width; ++x)
            if (data[y * row + x * 4 + 3] != 255) return false;
    return true;
}
// YU_FREEZELENS_NORMALIZE_END

static void yu_freezelens_LogFailure(NSString *stage) {
    // Never log the screenshot, its metadata, or a pixel dump.
    NSLog(@"[YuFreezeLens] Liquid Glass unavailable (%@).", stage);
}

static BOOL yu_freezelens_ValidScreen(CGRect bounds, CGPoint center) {
    // Reject tiny/astronomical geometry before converting CGFloat to GPU floats.
    return isfinite(bounds.origin.x) && isfinite(bounds.origin.y) &&
        isfinite(bounds.size.width) && isfinite(bounds.size.height) &&
        bounds.size.width >= 0.001 && bounds.size.height >= 0.001 &&
        bounds.size.width <= 1000000.0 && bounds.size.height <= 1000000.0 &&
        isfinite(center.x) && isfinite(center.y) &&
        isfinite(center.x - bounds.origin.x) && isfinite(center.y - bounds.origin.y) &&
        fabs(center.x - bounds.origin.x) <= 1000000.0 &&
        fabs(center.y - bounds.origin.y) <= 1000000.0;
}

@interface YuFreezeLensGlassView () <MTKViewDelegate> {
    MTKView *_yu_freezelens_metalView;
    id<MTLDevice> _yu_freezelens_device;
    id<MTLCommandQueue> _yu_freezelens_queue;
    id<MTLRenderPipelineState> _yu_freezelens_pipeline;
    id<MTLTexture> _yu_freezelens_texture;
    yu_freezelens_Uniforms _yu_freezelens_uniforms;
    BOOL _yu_freezelens_hasGeometry;
    BOOL _yu_freezelens_released;
}
- (void)yu_freezelens_resizeDrawable;
@end

@implementation YuFreezeLensGlassView

+ (NSString *)yu_freezelens_shaderSource {
    return yu_freezelens_MSL;
}

- (nullable instancetype)initWithImage:(UIImage *)image {
    if (![NSThread isMainThread]) {
        yu_freezelens_LogFailure(@"requires main thread");
        return nil;
    }
    UIImage *still = image.images.firstObject ?: image;
    CGImageRef cgImage = still.CGImage;
    if (!still || !cgImage || CGImageGetWidth(cgImage) == 0 || CGImageGetHeight(cgImage) == 0 ||
        !isfinite(still.size.width) || !isfinite(still.size.height) ||
        still.size.width <= 0.0 || still.size.height <= 0.0) {
        yu_freezelens_LogFailure(@"invalid image");
        return nil;
    }
    self = [super initWithFrame:CGRectMake(0.0, 0.0, 230.0, 230.0)];
    if (!self) return nil;
    _yu_freezelens_device = MTLCreateSystemDefaultDevice();
    _yu_freezelens_queue = [_yu_freezelens_device newCommandQueue];
    if (!_yu_freezelens_device || !_yu_freezelens_queue) {
        yu_freezelens_LogFailure(@"Metal device/queue");
        return nil;
    }

    MTLCompileOptions *compileOptions = [[MTLCompileOptions alloc] init];
    compileOptions.languageVersion = MTLLanguageVersion2_0;
    compileOptions.fastMathEnabled = YES;
    NSError *error = nil;
    // One compilation per instance, never per layout/gesture. No process-wide texture cache.
    id<MTLLibrary> library = [_yu_freezelens_device newLibraryWithSource:yu_freezelens_MSL
                                                              options:compileOptions error:&error];
    id<MTLFunction> vertex = [library newFunctionWithName:@"yu_freezelens_vertex"];
    id<MTLFunction> fragment = [library newFunctionWithName:@"yu_freezelens_fragment"];
    if (!library || !vertex || !fragment) {
        yu_freezelens_LogFailure(@"shader compilation");
        return nil;
    }
    MTLRenderPipelineDescriptor *pipeline = [[MTLRenderPipelineDescriptor alloc] init];
    pipeline.label = @"yu_freezelens_glass";
    pipeline.vertexFunction = vertex;
    pipeline.fragmentFunction = fragment;
    pipeline.rasterSampleCount = 1;
    MTLRenderPipelineColorAttachmentDescriptor *color = pipeline.colorAttachments[0];
    color.pixelFormat = MTLPixelFormatBGRA8Unorm;
    color.blendingEnabled = YES;
    color.rgbBlendOperation = MTLBlendOperationAdd;
    color.alphaBlendOperation = MTLBlendOperationAdd;
    color.sourceRGBBlendFactor = MTLBlendFactorOne;
    color.sourceAlphaBlendFactor = MTLBlendFactorOne;
    color.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    color.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    _yu_freezelens_pipeline = [_yu_freezelens_device newRenderPipelineStateWithDescriptor:pipeline error:&error];
    if (!_yu_freezelens_pipeline) {
        yu_freezelens_LogFailure(@"render pipeline");
        return nil;
    }

    // Normalize once before uploading: accept P3, grayscale, 16-bit and opaque/alpha
    // CGImages without relying on MTKTextureLoader's inferred format/alpha contract.
    CGContextRef snapshotContext = yu_freezelens_CreateSnapshotContext(cgImage);
    if (!snapshotContext || !CGBitmapContextGetData(snapshotContext)) {
        if (snapshotContext) CGContextRelease(snapshotContext);
        yu_freezelens_LogFailure(@"snapshot sRGB normalization");
        return nil;
    }
    if (!yu_freezelens_IsOpaqueSnapshotContext(snapshotContext)) {
        CGContextRelease(snapshotContext);
        yu_freezelens_LogFailure(@"transparent snapshot; original image fallback");
        return nil; // Do not double-composite transparent source pixels over the fallback.
    }
    size_t width = CGBitmapContextGetWidth(snapshotContext);
    size_t height = CGBitmapContextGetHeight(snapshotContext);
    MTLTextureDescriptor *texture = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
        width:width height:height mipmapped:NO];
    texture.usage = MTLTextureUsageShaderRead;
    texture.storageMode = MTLStorageModeShared;
    _yu_freezelens_texture = [_yu_freezelens_device newTextureWithDescriptor:texture];
    if (_yu_freezelens_texture) {
        _yu_freezelens_texture.label = @"yu_freezelens_normalized_srgb_snapshot";
        [_yu_freezelens_texture replaceRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0
            withBytes:CGBitmapContextGetData(snapshotContext)
            bytesPerRow:CGBitmapContextGetBytesPerRow(snapshotContext)];
    }
    CGContextRelease(snapshotContext); // Synchronous upload copied all bytes; release temporary CPU bitmap.
    if (!_yu_freezelens_texture) {
        yu_freezelens_LogFailure(@"snapshot texture");
        return nil;
    }

    // Display-oriented normalized UV -> raw CGImage UV. The bitmap keeps storage origin;
    // the vertex stage already makes local +Y point down, so no second vertical flip.
    switch (still.imageOrientation) {
        case UIImageOrientationUp:
            _yu_freezelens_uniforms.uvX = (vector_float4){1, 0, 0, 0};
            _yu_freezelens_uniforms.uvY = (vector_float4){0, 1, 0, 0}; break;
        case UIImageOrientationDown:
            _yu_freezelens_uniforms.uvX = (vector_float4){-1, 0, 1, 0};
            _yu_freezelens_uniforms.uvY = (vector_float4){0, -1, 1, 0}; break;
        case UIImageOrientationLeft:
            _yu_freezelens_uniforms.uvX = (vector_float4){0, -1, 1, 0};
            _yu_freezelens_uniforms.uvY = (vector_float4){1, 0, 0, 0}; break;
        case UIImageOrientationRight:
            _yu_freezelens_uniforms.uvX = (vector_float4){0, 1, 0, 0};
            _yu_freezelens_uniforms.uvY = (vector_float4){-1, 0, 1, 0}; break;
        case UIImageOrientationUpMirrored:
            _yu_freezelens_uniforms.uvX = (vector_float4){-1, 0, 1, 0};
            _yu_freezelens_uniforms.uvY = (vector_float4){0, 1, 0, 0}; break;
        case UIImageOrientationDownMirrored:
            _yu_freezelens_uniforms.uvX = (vector_float4){1, 0, 0, 0};
            _yu_freezelens_uniforms.uvY = (vector_float4){0, -1, 1, 0}; break;
        case UIImageOrientationLeftMirrored:
            _yu_freezelens_uniforms.uvX = (vector_float4){0, 1, 0, 0};
            _yu_freezelens_uniforms.uvY = (vector_float4){1, 0, 0, 0}; break;
        case UIImageOrientationRightMirrored:
            _yu_freezelens_uniforms.uvX = (vector_float4){0, -1, 1, 0};
            _yu_freezelens_uniforms.uvY = (vector_float4){-1, 0, 1, 0}; break;
    }

    self.opaque = NO;
    self.backgroundColor = UIColor.clearColor;
    self.userInteractionEnabled = NO;
    self.isAccessibilityElement = NO;
    _yu_freezelens_metalView = [[MTKView alloc] initWithFrame:self.bounds device:_yu_freezelens_device];
    if (!_yu_freezelens_metalView) {
        yu_freezelens_LogFailure(@"Metal view");
        return nil;
    }
    _yu_freezelens_metalView.paused = YES;
    _yu_freezelens_metalView.enableSetNeedsDisplay = YES;
    _yu_freezelens_metalView.autoResizeDrawable = NO;
    _yu_freezelens_metalView.opaque = NO;
    _yu_freezelens_metalView.backgroundColor = UIColor.clearColor;
    _yu_freezelens_metalView.userInteractionEnabled = NO;
    _yu_freezelens_metalView.isAccessibilityElement = NO;
    _yu_freezelens_metalView.framebufferOnly = YES;
    _yu_freezelens_metalView.colorPixelFormat = MTLPixelFormatBGRA8Unorm;
    _yu_freezelens_metalView.sampleCount = 1;
    _yu_freezelens_metalView.clearColor = MTLClearColorMake(0, 0, 0, 0);
    _yu_freezelens_metalView.hidden = YES; // Stay clear until valid host geometry arrives.
    CAMetalLayer *metalLayer = (CAMetalLayer *)_yu_freezelens_metalView.layer;
    metalLayer.opaque = NO;
    metalLayer.maximumDrawableCount = 2;
    metalLayer.allowsNextDrawableTimeout = YES;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    metalLayer.colorspace = space;
    if (space) CGColorSpaceRelease(space);
    _yu_freezelens_metalView.delegate = self; // MTKView's delegate is weak.
    [self addSubview:_yu_freezelens_metalView];
    return self;
}

- (void)yu_freezelens_updateForBounds:(CGRect)screenBounds
                             center:(CGPoint)screenCenter
                               zoom:(CGFloat)zoom
                           diameter:(CGFloat)diameter {
    if (![NSThread isMainThread] || _yu_freezelens_released) return;
    if (!yu_freezelens_ValidScreen(screenBounds, screenCenter)) {
        _yu_freezelens_hasGeometry = NO;
        _yu_freezelens_metalView.hidden = YES;
        return;
    }
    CGFloat z = isfinite(zoom) ? MIN(6.0, MAX(1.0, zoom)) : 1.0;
    CGFloat d = isfinite(diameter) && diameter > 0.0 ? MIN(420.0, MAX(1.0, diameter)) : 230.0;
    CGFloat x = screenCenter.x - screenBounds.origin.x;
    CGFloat y = screenCenter.y - screenBounds.origin.y;
    _yu_freezelens_uniforms.screen = (vector_float4){(float)screenBounds.size.width,
        (float)screenBounds.size.height, (float)x, (float)y};
    _yu_freezelens_uniforms.lens.z = (float)z;
    // Gently shift a fixed upper-left light with screen position, never with a sensor.
    CGFloat nx = MIN(1.0, MAX(0.0, x / screenBounds.size.width)) - 0.5;
    CGFloat ny = MIN(1.0, MAX(0.0, y / screenBounds.size.height)) - 0.5;
    vector_float2 light = simd_normalize((vector_float2){(float)(-0.65 + 0.22 * nx),
                                                       (float)(-0.78 + 0.16 * ny)});
    _yu_freezelens_uniforms.light = (vector_float4){light.x, light.y, 0.75f, 0.0f};
    _yu_freezelens_hasGeometry = YES;
    // Changing bounds preserves this view's center and does not move the host lens.
    CGRect local = CGRectMake(0.0, 0.0, d, d);
    if (!CGRectEqualToRect(self.bounds, local)) self.bounds = local;
    [self yu_freezelens_resizeDrawable];
    [_yu_freezelens_metalView setNeedsDisplay]; // UIKit coalesces rapid pan/pinch updates.
}

- (void)yu_freezelens_resizeDrawable {
    MTKView *view = _yu_freezelens_metalView;
    if (!view || _yu_freezelens_released) return;
    CGSize size = self.bounds.size;
    if (!isfinite(size.width) || !isfinite(size.height) ||
        size.width <= 0.0 || size.height <= 0.0 ||
        size.width > 1000000.0 || size.height > 1000000.0) {
        view.hidden = YES;
        return;
    }
    view.frame = self.bounds;
    CGFloat scale = (self.window.screen ?: UIScreen.mainScreen).scale;
    scale = isfinite(scale) && scale > 0.0 ? MIN(2.0, scale) : 1.0;
    scale = MIN(scale, 840.0 / MAX(size.width, size.height));
    CGSize pixels = CGSizeMake(MAX(1.0, ceil(size.width * scale)),
                               MAX(1.0, ceil(size.height * scale)));
    view.contentScaleFactor = scale;
    if (!CGSizeEqualToSize(view.drawableSize, pixels)) view.drawableSize = pixels;
    _yu_freezelens_uniforms.lens.x = (float)size.width;
    _yu_freezelens_uniforms.lens.y = (float)size.height;
    _yu_freezelens_uniforms.lens.w = (float)(MIN(size.width, size.height) * 0.5);
    view.hidden = !_yu_freezelens_hasGeometry;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self yu_freezelens_resizeDrawable];
    if (_yu_freezelens_hasGeometry) [_yu_freezelens_metalView setNeedsDisplay];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self yu_freezelens_resizeDrawable];
    if (self.window && _yu_freezelens_hasGeometry) [_yu_freezelens_metalView setNeedsDisplay];
}

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {
    (void)size;
    if (!_yu_freezelens_released && _yu_freezelens_hasGeometry) [view setNeedsDisplay];
}

- (void)drawInMTKView:(MTKView *)view {
    if (![NSThread isMainThread] || _yu_freezelens_released || !_yu_freezelens_hasGeometry ||
        view != _yu_freezelens_metalView || view.hidden ||
        !_yu_freezelens_texture || !_yu_freezelens_pipeline || !_yu_freezelens_queue) return;
    MTLRenderPassDescriptor *pass = view.currentRenderPassDescriptor;
    if (!pass) return; // Detached/offscreen views need not have a drawable yet.
    id<CAMetalDrawable> drawable = view.currentDrawable;
    if (!drawable) return;
    // commandBuffer (NOT commandBufferWithUnretainedReferences) keeps in-flight resources safe.
    id<MTLCommandBuffer> command = [_yu_freezelens_queue commandBuffer];
    if (!command) return;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
    id<MTLRenderCommandEncoder> encoder = [command renderCommandEncoderWithDescriptor:pass];
    if (!encoder) return;
    yu_freezelens_Uniforms uniforms = _yu_freezelens_uniforms;
    [encoder setRenderPipelineState:_yu_freezelens_pipeline];
    [encoder setFragmentTexture:_yu_freezelens_texture atIndex:0];
    // Metal copies these 80 bytes now; consecutive gestures cannot overwrite in-flight uniforms.
    [encoder setFragmentBytes:&uniforms length:sizeof(uniforms) atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder endEncoding];
    [command presentDrawable:drawable];
    [command commit]; // No completion block, view capture, wait, notification or repeating loop.
}

- (void)yu_freezelens_releaseResources {
    if (![NSThread isMainThread] || _yu_freezelens_released) return;
    _yu_freezelens_released = YES;
    _yu_freezelens_hasGeometry = NO;
    MTKView *view = _yu_freezelens_metalView;
    view.delegate = nil;
    view.paused = YES;
    view.enableSetNeedsDisplay = NO;
    view.hidden = YES;
    [view releaseDrawables];
    [view removeFromSuperview];
    _yu_freezelens_metalView = nil;
    _yu_freezelens_texture = nil;
    _yu_freezelens_pipeline = nil;
    _yu_freezelens_queue = nil;
    _yu_freezelens_device = nil;
    _yu_freezelens_uniforms = (yu_freezelens_Uniforms){0};
    // ARC also releases everything on deallocation if the host omits explicit teardown.
    // Already-submitted work owns its resources only until the GPU finishes; no CPU wait.
}

@end

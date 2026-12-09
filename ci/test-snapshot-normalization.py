#!/usr/bin/env python3
"""Extract and test the actual CPU normalization helper on macOS CoreGraphics, not device Metal."""
import pathlib,sys,subprocess,platform
ROOT=pathlib.Path(__file__).resolve().parents[1]
source=(ROOT/'Sources/YuFreezeLensGlassView.m').read_text()
helper=source.split('// YU_FREEZELENS_NORMALIZE_BEGIN',1)[1].split('// YU_FREEZELENS_NORMALIZE_END',1)[0]
assert helper.count('CGContextDrawImage(')==1
assert 'CGContextScaleCTM' not in helper and 'width > 16777216 / height' in helper
fixture=r'''
#include <CoreGraphics/CoreGraphics.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#define CHECK(x) do { if (!(x)) { fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x); exit(1); } } while(0)
'''+helper+r'''
static unsigned checks = 0;
static void rgbaFixture(CFStringRef spaceName, CGImageAlphaInfo alpha) {
    uint8_t bytes[24] = { 201,52,31,255, 23,190,83,255,
        59,90,220,255, 167,109,44,255, 100,120,155,128, 20,63,82,64 };
    const bool premultiplied = alpha==kCGImageAlphaPremultipliedLast;
    if (premultiplied) for (size_t i=0;i<6;i++) for (int c=0;c<3;c++)
        bytes[i*4+c]=(uint8_t)lround(bytes[i*4+c]*bytes[i*4+3]/255.0);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(spaceName);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL,bytes,sizeof(bytes),NULL);
    CGImageRef image = CGImageCreate(2,3,8,32,8,space,alpha|kCGBitmapByteOrder32Big,provider,NULL,false,kCGRenderingIntentDefault);
    CHECK(image);
    CGContextRef out = yu_freezelens_CreateSnapshotContext(image);
    CHECK(out && CGBitmapContextGetWidth(out)==2 && CGBitmapContextGetHeight(out)==3);
    CHECK(CGColorSpaceGetModel(CGBitmapContextGetColorSpace(out))==kCGColorSpaceModelRGB);
    CHECK(CGBitmapContextGetAlphaInfo(out)==kCGImageAlphaPremultipliedFirst);
    CHECK(yu_freezelens_IsOpaqueSnapshotContext(out)==(alpha==kCGImageAlphaNoneSkipLast));checks++;
    const uint8_t *data=CGBitmapContextGetData(out); size_t stride=CGBitmapContextGetBytesPerRow(out);
    // Independent CGColor conversion oracle; the asymmetric six-pixel fixture also checks row/orientation order.
    for (size_t i=0;i<6;i++) {
        CGFloat a = alpha==kCGImageAlphaNoneSkipLast ? 1.0 : bytes[i*4+3]/255.0;
        CGFloat rgba[4]={bytes[i*4]/255.0,bytes[i*4+1]/255.0,bytes[i*4+2]/255.0,a};
        if (premultiplied) for (int c=0;c<3;c++) rgba[c]/=a;
        CGColorRef color=CGColorCreate(space,rgba);
        CGColorRef matched=CGColorCreateCopyByMatchingToColorSpace(srgb,kCGRenderingIntentDefault,color,NULL);
        CHECK(matched); const CGFloat *expected=CGColorGetComponents(matched);
        const uint8_t *pixel=data+(i/2)*stride+(i%2)*4;
        for (int channel=0;channel<3;channel++) {
            double target=fmin(1.0,fmax(0.0,expected[channel]))*a*255;
            if (fabs(pixel[2-channel]-target)>3.0) {
                fprintf(stderr,"space %s fixture %zu channel %d actual %u expected %.3f\n",
                    CFEqual(spaceName,kCGColorSpaceSRGB)?"sRGB":"DisplayP3",i,channel,pixel[2-channel],target);exit(1);
            }
            checks++;
        }
        CHECK(abs((int)pixel[3]-(int)lround(a*255))<=1);checks++;
        CGColorRelease(matched);CGColorRelease(color);
    }
    // An image may declare alpha yet contain only opaque pixels: do not reject by format flags.
    uint8_t *opaquePixels=CGBitmapContextGetData(out);
    for (size_t i=0;i<6;i++) opaquePixels[(i/2)*stride+(i%2)*4+3]=255;
    CHECK(yu_freezelens_IsOpaqueSnapshotContext(out));checks++;
    CGContextRelease(out);CGImageRelease(image);CGDataProviderRelease(provider);
    CGColorSpaceRelease(space);CGColorSpaceRelease(srgb);
}
static void grayscaleFixture(int bits) {
    uint16_t wide[2]={8192,57344};uint8_t narrow[2]={32,224};
    const void *bytes=bits==16?(const void *)wide:(const void *)narrow;
    CGColorSpaceRef space=CGColorSpaceCreateDeviceGray();
    CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,bytes,(size_t)bits/4,NULL);
    CGImageRef image=CGImageCreate(1,2,bits,bits,bits/8,space,
        kCGImageAlphaNone|(bits==16?kCGBitmapByteOrder16Little:kCGBitmapByteOrderDefault),provider,NULL,false,kCGRenderingIntentDefault);
    CHECK(image);CGContextRef out=yu_freezelens_CreateSnapshotContext(image);CHECK(out);
    const uint8_t *p=CGBitmapContextGetData(out);size_t row=CGBitmapContextGetBytesPerRow(out);
    CHECK(p[0]==p[1] && p[1]==p[2] && p[3]==255);
    CHECK(p[row]==p[row+1] && p[row+1]==p[row+2] && p[row+3]==255);
    CHECK(p[0]<p[row]);CHECK(yu_freezelens_IsOpaqueSnapshotContext(out));checks+=4;
    CGContextRelease(out);CGImageRelease(image);CGDataProviderRelease(provider);CGColorSpaceRelease(space);
}
int main(void) {
    CHECK(yu_freezelens_CreateSnapshotContext(NULL)==NULL);
    rgbaFixture(kCGColorSpaceSRGB,kCGImageAlphaLast);
    rgbaFixture(kCGColorSpaceSRGB,kCGImageAlphaNoneSkipLast);
    rgbaFixture(kCGColorSpaceDisplayP3,kCGImageAlphaLast);
    rgbaFixture(kCGColorSpaceDisplayP3,kCGImageAlphaNoneSkipLast);
    rgbaFixture(kCGColorSpaceSRGB,kCGImageAlphaPremultipliedLast);
    rgbaFixture(kCGColorSpaceDisplayP3,kCGImageAlphaPremultipliedLast);
    grayscaleFixture(8);grayscaleFixture(16);
    printf("Production CoreGraphics normalization: %u color/alpha/row checks, P3/sRGB/opaque/gray8/gray16; macOS CPU, not device GPU\n",checks);
    return 0;
}
'''
path=pathlib.Path(sys.argv[1] if len(sys.argv)>1 else '/tmp/yu-freezelens-normalization.c')
path.write_text(fixture)
print('Extracted actual normalization helper and asymmetric native fixture:',path)
if '--run' in sys.argv:
 assert platform.system()=='Darwin', 'Native CoreGraphics checks must run on macOS'
 exe=path.with_suffix('')
 subprocess.run(['xcrun','clang','-Wall','-Werror','-std=c11',str(path),'-framework','CoreGraphics','-framework','CoreFoundation','-o',str(exe)],check=True)
 subprocess.run([str(exe)],check=True)

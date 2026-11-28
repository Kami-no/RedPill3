//
//  MatrixTexture+Tests.m
//  Test-only category implementing test accessor for loadBitmap:.
//

#import "MatrixTexture+Tests.h"

@implementation MatrixTexture (Tests)

- (BOOL)testLoadBitmap:(NSString *)filename {
    // Suppress ARC warnings — test code only
    #pragma clang diagnostic push
    #pragma clang diagnostic ignored "-Warc-perform-selector-leaks"
    return (BOOL)[self performSelector:@selector(loadBitmap:) withObject:filename];
    #pragma clang diagnostic pop
}

@end

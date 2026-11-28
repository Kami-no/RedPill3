//
//  MatrixTexture+Tests.h
//  Test-only category exposing internal methods for validation tests.
//

#import "MatrixTexture.h"

@interface MatrixTexture (Tests)

- (BOOL)testLoadBitmap:(NSString *)filename;

@end

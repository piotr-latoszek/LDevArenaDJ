#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
/// Wykonuje blok i przechwytuje wyjątek Objective-C (np. z AVAudioEngine). Zwraca NO, gdy wystąpił wyjątek.
BOOL ArenaTry(void (NS_NOESCAPE ^block)(void), NSString * _Nullable * _Nullable reason);
NS_ASSUME_NONNULL_END

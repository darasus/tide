#pragma once
#include <stdint.h>

typedef struct TideEngine TideEngine;
// The caller owns the engine and any returned strings (including errors).
TideEngine *_Nullable tide_open(const char *_Nonnull config, char *_Nullable *_Nonnull error);
void tide_close(TideEngine *_Nonnull engine);
void tide_free(char *_Nonnull string);
char *_Nullable tide_snapshot(const TideEngine *_Nonnull engine);
void tide_limits(const TideEngine *_Nonnull engine, uint32_t download, uint32_t upload);

// Invoked exactly once, possibly on a worker thread. The error is borrowed for this call.
typedef void (*TideCompletion)(void *_Nonnull context, const char *_Nullable error);
void tide_submit(const TideEngine *_Nonnull engine, const char *_Nonnull command,
                 void *_Nonnull context, TideCompletion _Nonnull completion);

#pragma once
#include "body_scale.h"
#ifdef __cplusplus
extern "C" {
#endif
// Destination must be a freshly created private staging directory.
// Returns null on success or a static, user-facing diagnostic.
const char *petExtractPack(const char *archive, const char *destination);
const char *petAppVersion(void);
#ifdef __cplusplus
}
#endif

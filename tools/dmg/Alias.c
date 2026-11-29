#include "Alias.h"
#include <CoreServices/CoreServices.h>

CFDataRef AppPlanterCreateImageAlias(const char *path) {
    FSRef ref;
    AliasHandle alias = NULL;
    if (FSPathMakeRef((const UInt8 *)path, &ref, NULL) != noErr ||
        FSNewAlias(NULL, &ref, &alias) != noErr || alias == NULL) {
        return NULL;
    }
    HLock((Handle)alias);
    CFDataRef data = CFDataCreate(kCFAllocatorDefault, (const UInt8 *)*alias,
                                  GetHandleSize((Handle)alias));
    HUnlock((Handle)alias);
    DisposeHandle((Handle)alias);
    return data;
}

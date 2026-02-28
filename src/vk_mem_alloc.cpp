#include <cstdio>

#ifndef NDEBUG
#define VMA_DEBUG_LOG_FORMAT(format, ...) fprintf(stderr, "[VMA] " format "\n", __VA_ARGS__)
#endif

#define VMA_IMPLEMENTATION
#include "vk_mem_alloc.h"
#include <stdbool.h>
#include <stdint.h>

void *stitch_png_open(const char *path, int32_t width, int32_t height);
bool stitch_png_rows(void *writer, const uint8_t *rgba, int32_t rows);
bool stitch_png_finish(void *writer);
void stitch_png_close(void *writer);
bool stitch_jpeg_write(const char *bitmap, const char *target, int32_t width, int32_t height);
bool stitch_heic_write(const char *bitmap, const char *target, int32_t width, int32_t height);

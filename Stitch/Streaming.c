#include "Streaming.h"
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <zlib.h>

typedef struct {
    FILE *file;
    z_stream stream;
    int32_t width;
    int32_t remaining;
    uint8_t output[32768];
} PNG;

static bool word(FILE *f, uint32_t n) {
    const uint8_t bytes[] = {n >> 24, n >> 16, n >> 8, n};
    return fwrite(bytes, 1, sizeof(bytes), f) == sizeof(bytes);
}

static bool chunk(FILE *f, const char name[4], const uint8_t *data, uint32_t size) {
    uLong crc = crc32(0, (const Bytef *)name, 4);
    if (size) crc = crc32(crc, data, size);
    return word(f, size) && fwrite(name, 1, 4, f) == 4 &&
           (!size || fwrite(data, 1, size, f) == size) && word(f, (uint32_t)crc);
}

void *stitch_png_open(const char *path, int32_t width, int32_t height) {
    if (width <= 0 || height <= 0) return NULL;
    PNG *png = calloc(1, sizeof(PNG));
    if (!png) return NULL;
    png->file = fopen(path, "wb");
    if (!png->file || deflateInit(&png->stream, 3) != Z_OK) {
        if (png->file) fclose(png->file);
        free(png);
        return NULL;
    }
    png->width = width;
    png->remaining = height;
    const uint8_t signature[] = {137, 80, 78, 71, 13, 10, 26, 10};
    const uint8_t header[] = {width >> 24, width >> 16, width >> 8, width,
                              height >> 24, height >> 16, height >> 8, height, 8, 6, 0, 0, 0};
    const uint8_t srgb[] = {0};
    if (fwrite(signature, 1, sizeof(signature), png->file) != sizeof(signature) ||
        !chunk(png->file, "IHDR", header, sizeof(header)) || !chunk(png->file, "sRGB", srgb, sizeof(srgb))) {
        stitch_png_close(png);
        return NULL;
    }
    return png;
}

static bool compress_bytes(PNG *png, const uint8_t *data, uInt count, int mode) {
    png->stream.next_in = (Bytef *)data;
    png->stream.avail_in = count;
    do {
        png->stream.next_out = png->output;
        png->stream.avail_out = sizeof(png->output);
        int status = deflate(&png->stream, mode);
        if (status != Z_OK && status != Z_STREAM_END && status != Z_BUF_ERROR) return false;
        uint32_t size = (uint32_t)(sizeof(png->output) - png->stream.avail_out);
        if (size && !chunk(png->file, "IDAT", png->output, size)) return false;
        if (status == Z_STREAM_END) return true;
        if (status == Z_BUF_ERROR) return mode == Z_NO_FLUSH && png->stream.avail_in == 0;
    } while (png->stream.avail_in || !png->stream.avail_out || mode == Z_FINISH);
    return true;
}

bool stitch_png_rows(void *writer, const uint8_t *rgba, int32_t rows) {
    PNG *png = writer;
    if (rows <= 0 || rows > png->remaining) return false;
    const uint8_t filter = 0;
    const size_t stride = (size_t)png->width * 4;
    for (int32_t row = 0; row < rows; row++) {
        if (!compress_bytes(png, &filter, 1, Z_NO_FLUSH) ||
            !compress_bytes(png, rgba + row * stride, (uInt)stride, Z_NO_FLUSH)) return false;
    }
    png->remaining -= rows;
    return true;
}

bool stitch_png_finish(void *writer) {
    PNG *png = writer;
    return png->remaining == 0 && compress_bytes(png, NULL, 0, Z_FINISH) &&
           chunk(png->file, "IEND", NULL, 0) && fflush(png->file) == 0;
}

void stitch_png_close(void *writer) {
    PNG *png = writer;
    deflateEnd(&png->stream);
    fclose(png->file);
    free(png);
}

static size_t bitmap_read(void *info, void *buffer, off_t position, size_t count) {
    FILE *file = info;
    size_t total = 0;
    while (total < count) {
        ssize_t readBytes = pread(fileno(file), (uint8_t *)buffer + total, count - total, position + (off_t)total);
        if (readBytes < 0 && errno == EINTR) continue;
        if (readBytes <= 0) break;
        total += (size_t)readBytes;
    }
    return total;
}

static void bitmap_close(void *info) { fclose(info); }

static bool bitmap_write(const char *bitmap, const char *target, int32_t width, int32_t height, CFStringRef type) {
    FILE *file = fopen(bitmap, "rb");
    if (!file) return false;
    CGDataProviderDirectCallbacks callbacks = {0, NULL, NULL, bitmap_read, bitmap_close};
    CGDataProviderRef provider = CGDataProviderCreateDirect(file, (off_t)width * height * 4, &callbacks);
    if (!provider) { fclose(file); return false; }
    CGColorSpaceRef color = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate(width, height, 8, 32, (size_t)width * 4, color,
                                     kCGImageAlphaNoneSkipLast, provider, NULL, false, kCGRenderingIntentDefault);
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)target, strlen(target), false);
    CGImageDestinationRef destination = url ? CGImageDestinationCreateWithURL(url, type, 1, NULL) : NULL;
    bool success = false;
    if (image && destination) {
        double quality = 0.93;
        CFNumberRef number = CFNumberCreate(NULL, kCFNumberDoubleType, &quality);
        const void *keys[] = {kCGImageDestinationLossyCompressionQuality};
        const void *values[] = {number};
        CFDictionaryRef options = CFDictionaryCreate(NULL, keys, values, 1,
                            &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CGImageDestinationAddImage(destination, image, options);
        success = CGImageDestinationFinalize(destination);
        CFRelease(options);
        CFRelease(number);
    }
    if (destination) CFRelease(destination);
    if (url) CFRelease(url);
    if (image) CGImageRelease(image);
    CGColorSpaceRelease(color);
    CGDataProviderRelease(provider);
    return success;
}

bool stitch_jpeg_write(const char *bitmap, const char *target, int32_t width, int32_t height) {
    return bitmap_write(bitmap, target, width, height, CFSTR("public.jpeg"));
}

bool stitch_heic_write(const char *bitmap, const char *target, int32_t width, int32_t height) {
    return bitmap_write(bitmap, target, width, height, CFSTR("public.heic"));
}

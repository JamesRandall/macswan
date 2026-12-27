// The emulator core (Rust) as C: see ffi/src/lib.rs.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/// A console with something to run in it, its debugger and rewind. Use it from one thread at a time.
typedef struct SwanSession SwanSession;

#define SWAN_SOUND_RATE 48000
/// Dots in a small picture: 80 by 51, or the other way for a screen that's held upright.
#define SWAN_THUMB_SIZE 4080

/// From JSON: {"path": a cartridge, a program or its source, "console": "auto", "wonderswan", "color", "crystal" or "pcv2",
/// "turn": "auto", "none", "right", "left" or "over", "headphones": or false for its own speaker, "time": seconds since 1970, where
/// the user is, "owner": a name, "boot": boot ROMs to use, one or a list (or there's our own)}.
/// NULL if it can't, with why in `error` (free it with swan_string_free).
SwanSession *swan_new(const char *description, char **error);
void swan_free(SwanSession *s);
void swan_string_free(char *s);
void swan_bytes_free(uint8_t *p, size_t length);

/// Runs for at most `cycles`: 0 it did, 1 a frame ended, 2 the debugger stopped it.
int32_t swan_run(SwanSession *s, uint64_t cycles);
uint64_t swan_now(const SwanSession *s);
/// Its cycles, a second.
double swan_hz(const SwanSession *s);
double swan_refresh_rate(const SwanSession *s);
/// Whether it's gone where there's no memory to run a program from.
bool swan_crashed(const SwanSession *s);
/// The last whole frame, RGBA, the right way up, until it next runs or this is asked again: 224 by 144, or 144 by 224.
const uint32_t *swan_frame(SwanSession *s, uint32_t *width, uint32_t *height, uint64_t *number);
/// What's in memory as a picture, RGBA: "screen", "tiles", "map", "sprites", "sprite" or "palette". Free it with swan_bytes_free. NULL if there isn't one.
uint8_t *swan_picture(const SwanSession *s, const char *what, const char *arguments, uint32_t *width, uint32_t *height, size_t *length);
/// Takes the sound made since last time: 48 kHz, left and right. Says how many numbers.
size_t swan_audio(SwanSession *s, int16_t *out, size_t max);

/// What's held, with the picture the right way up. From the lowest bit: up, right, down and left on what steers (the X buttons,
/// or held upright the Ys), the same four on the others, A, B, start.
void swan_input(SwanSession *s, uint16_t buttons);

/// Everything else, as JSON: {"ok": …} or {"error": "…"}. With no session, the few that don't need one.
char *swan_command(SwanSession *s, const char *name, const char *arguments);
void swan_peek(const SwanSession *s, uint32_t address, uint8_t *out, size_t length);
bool swan_poke(SwanSession *s, uint32_t address, const uint8_t *data, size_t length);

/// Free it with swan_bytes_free.
uint8_t *swan_save_state(SwanSession *s, size_t *length);
/// NULL if it worked, or why it didn't.
char *swan_load_state(SwanSession *s, const uint8_t *data, size_t length);

/// What games have saved on the cartridge, and its clock; or none, if it can't or nothing has been. Free it with swan_bytes_free.
uint8_t *swan_ram(const SwanSession *s, size_t *length);
bool swan_load_ram(SwanSession *s, const uint8_t *data, size_t length);

/// A small picture of a moment there is to go back to, how big it is, and when it was.
uint64_t swan_thumbnail(const SwanSession *s, size_t index, uint32_t *out, uint32_t *width, uint32_t *height);

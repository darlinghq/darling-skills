/*
 Copyright (C) 2026 Lubos Dolezel

 Licensed under the MIT license, the same as the rest of this project.
*/
// Host helper for Wayland GUI tests: one virtual pointer that lives as long as the process, so the seat keeps its
// pointer capability between the commands (a pointer that exists only for one command, as wlrctl makes
// it, takes the capability away again before the next one and the client never sees a click).
// Reads commands from stdin, one per line:
//   move <x> <y>   absolute position in the output coordinates of a WIDTHxHEIGHT output (WIDTH and
//                  HEIGHT are the environment values, default 1920x1080)
//   rel <dx> <dy>  move by that much; an application that has locked the pointer sees only such motion
//   press | release | click   the left button
//   quit
// Prints POINTER_READY when the pointer exists and "DONE <command>" after each command.
#define _GNU_SOURCE
#include <wayland-client.h>
#include "virtual-pointer-client.h"
#include <linux/input-event-codes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static struct wl_seat *seat;
static struct zwlr_virtual_pointer_manager_v1 *manager;

static void global(void *data, struct wl_registry *r, uint32_t id, const char *name, uint32_t version) {
    if (!strcmp(name, "wl_seat") && seat == NULL)
        seat = wl_registry_bind(r, id, &wl_seat_interface, 1);
    else if (!strcmp(name, "zwlr_virtual_pointer_manager_v1"))
        manager = wl_registry_bind(r, id, &zwlr_virtual_pointer_manager_v1_interface, 1);
}
static void removed(void *data, struct wl_registry *r, uint32_t id) {}
static const struct wl_registry_listener listener = {global, removed};

static uint32_t now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint32_t) (ts.tv_sec * 1000 + ts.tv_nsec / 1000000);
}

int main(void) {
    uint32_t width = getenv("WIDTH") ? atoi(getenv("WIDTH")) : 1920;
    uint32_t height = getenv("HEIGHT") ? atoi(getenv("HEIGHT")) : 1080;
    struct wl_display *d = wl_display_connect(NULL);
    if (d == NULL) { fprintf(stderr, "no compositor\n"); return 2; }
    struct wl_registry *r = wl_display_get_registry(d);
    wl_registry_add_listener(r, &listener, NULL);
    wl_display_roundtrip(d);
    if (seat == NULL || manager == NULL) { fprintf(stderr, "no seat or virtual pointer manager\n"); return 2; }
    struct zwlr_virtual_pointer_v1 *pointer = zwlr_virtual_pointer_manager_v1_create_virtual_pointer(manager, seat);
    wl_display_roundtrip(d);
    printf("POINTER_READY\n");
    fflush(stdout);

    char line[128];
    while (fgets(line, sizeof line, stdin) != NULL) {
        unsigned x, y;
        int dx, dy;
        line[strcspn(line, "\n")] = 0;
        if (sscanf(line, "move %u %u", &x, &y) == 2) {
            zwlr_virtual_pointer_v1_motion_absolute(pointer, now(), x, y, width, height);
            zwlr_virtual_pointer_v1_frame(pointer);
        } else if (sscanf(line, "rel %d %d", &dx, &dy) == 2) {
            zwlr_virtual_pointer_v1_motion(pointer, now(), wl_fixed_from_int(dx), wl_fixed_from_int(dy));
            zwlr_virtual_pointer_v1_frame(pointer);
        } else if (!strcmp(line, "press") || !strcmp(line, "click")) {
            zwlr_virtual_pointer_v1_button(pointer, now(), BTN_LEFT, 1);
            zwlr_virtual_pointer_v1_frame(pointer);
            if (!strcmp(line, "click")) {
                wl_display_roundtrip(d);
                zwlr_virtual_pointer_v1_button(pointer, now(), BTN_LEFT, 0);
                zwlr_virtual_pointer_v1_frame(pointer);
            }
        } else if (!strcmp(line, "release")) {
            zwlr_virtual_pointer_v1_button(pointer, now(), BTN_LEFT, 0);
            zwlr_virtual_pointer_v1_frame(pointer);
        } else if (!strcmp(line, "quit")) {
            break;
        }
        wl_display_roundtrip(d);
        printf("DONE %s\n", line);
        fflush(stdout);
    }
    zwlr_virtual_pointer_v1_destroy(pointer);
    wl_display_roundtrip(d);
    return 0;
}

/* A native Wayland client; fake input is confined to the private test parent. */
#define _GNU_SOURCE
#include <assert.h>
#include <fcntl.h>
#include <linux/input-event-codes.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>
#include "fake-input-client.h"
#include "pointer-constraints-unstable-v1-client.h"
#include "relative-pointer-unstable-v1-client.h"
#include "xdg-shell-client.h"

struct connection {
    struct wl_display *display;
    struct wl_compositor *compositor;
    struct wl_shm *shm;
    struct wl_seat *seat;
    struct xdg_wm_base *shell;
    struct org_kde_kwin_fake_input *fake;
    struct zwp_pointer_constraints_v1 *constraints;
    struct zwp_relative_pointer_manager_v1 *relative;
};

struct window {
    struct wl_surface *surface;
    struct xdg_surface *xdg;
    struct xdg_toplevel *toplevel;
    struct wl_buffer *buffer;
    bool configured;
};

static struct connection outer, inner;
static struct wl_surface *pointer_focus;
static unsigned motion_count, relative_count, lock_count, confine_count, unconfine_count;

static void ping(void *data, struct xdg_wm_base *shell, uint32_t serial)
{
    xdg_wm_base_pong(shell, serial);
}

static const struct xdg_wm_base_listener shell_listener = {ping};

static void global(void *data, struct wl_registry *registry, uint32_t name,
                   const char *interface, uint32_t version)
{
    struct connection *c = data;
#define BIND(field, type, maximum) \
    if (strcmp(interface, #type) == 0) { \
        c->field = wl_registry_bind(registry, name, &type##_interface, version < maximum ? version : maximum); \
    }
    BIND(compositor, wl_compositor, 4)
    BIND(shm, wl_shm, 1)
    BIND(seat, wl_seat, 1)
    BIND(shell, xdg_wm_base, 1)
    BIND(fake, org_kde_kwin_fake_input, 4)
    BIND(constraints, zwp_pointer_constraints_v1, 1)
    BIND(relative, zwp_relative_pointer_manager_v1, 1)
#undef BIND
}

static void global_remove(void *data, struct wl_registry *registry, uint32_t name) {}
static const struct wl_registry_listener registry_listener = {global, global_remove};

static void connect_to(struct connection *c, const char *socket)
{
    for (unsigned attempt = 0; attempt < 3000 && !c->display; ++attempt) {
        c->display = wl_display_connect(socket);
        if (!c->display) {
            usleep(25000);
        }
    }
    if (!c->display) {
        perror(socket);
        exit(EXIT_FAILURE);
    }
    struct wl_registry *registry = wl_display_get_registry(c->display);
    wl_registry_add_listener(registry, &registry_listener, c);
    if (wl_display_roundtrip(c->display) < 0) {
        fprintf(stderr, "%s: initial registry roundtrip: %s\n", socket, strerror(wl_display_get_error(c->display)));
        exit(EXIT_FAILURE);
    }
    assert(c->compositor && c->shm && c->seat && c->shell);
    xdg_wm_base_add_listener(c->shell, &shell_listener, NULL);
}

static void tick(void)
{
    assert(wl_display_roundtrip(outer.display) >= 0);
    assert(wl_display_roundtrip(inner.display) >= 0);
    usleep(20000);
}

#define WAIT(condition) \
    do { \
        for (unsigned attempt = 0; attempt < 250 && !(condition); ++attempt) { \
            tick(); \
        } \
        assert(condition); \
    } while (0)

static void settle(void)
{
    for (unsigned step = 0; step < 15; ++step) {
        tick();
    }
}

static void configure(void *data, struct xdg_surface *surface, uint32_t serial)
{
    struct window *w = data;
    xdg_surface_ack_configure(surface, serial);
    if (!w->configured) {
        wl_surface_attach(w->surface, w->buffer, 0, 0);
        wl_surface_damage(w->surface, 0, 0, 640, 480);
    }
    wl_surface_commit(w->surface);
    w->configured = true;
}

static const struct xdg_surface_listener surface_listener = {configure};

static void map_fullscreen(struct connection *c, struct window *w)
{
    const int size = 640 * 480 * 4;
    int fd = memfd_create("capture-test", MFD_CLOEXEC);
    assert(fd >= 0 && ftruncate(fd, size) == 0);
    uint32_t *pixels = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    assert(pixels != MAP_FAILED);
    for (int i = 0; i < size / 4; ++i) {
        pixels[i] = 0xff346699;
    }
    munmap(pixels, size);
    struct wl_shm_pool *pool = wl_shm_create_pool(c->shm, fd, size);
    close(fd);
    w->buffer = wl_shm_pool_create_buffer(pool, 0, 640, 480, 640 * 4, WL_SHM_FORMAT_XRGB8888);
    wl_shm_pool_destroy(pool);
    w->surface = wl_compositor_create_surface(c->compositor);
    w->xdg = xdg_wm_base_get_xdg_surface(c->shell, w->surface);
    xdg_surface_add_listener(w->xdg, &surface_listener, w);
    w->toplevel = xdg_surface_get_toplevel(w->xdg);
    xdg_toplevel_set_title(w->toplevel, "Native pointer constraint fixture");
    xdg_toplevel_set_fullscreen(w->toplevel, NULL);
    wl_surface_commit(w->surface);
    WAIT(w->configured);
}

static void close_window(struct window *w)
{
    xdg_toplevel_destroy(w->toplevel);
    xdg_surface_destroy(w->xdg);
    wl_surface_destroy(w->surface);
    wl_buffer_destroy(w->buffer);
}

static void enter(void *data, struct wl_pointer *pointer, uint32_t serial,
                  struct wl_surface *surface, wl_fixed_t x, wl_fixed_t y)
{
    pointer_focus = surface;
}

static void leave(void *data, struct wl_pointer *pointer, uint32_t serial, struct wl_surface *surface)
{
    pointer_focus = NULL;
}

static void motion(void *data, struct wl_pointer *pointer, uint32_t time, wl_fixed_t x, wl_fixed_t y)
{
    ++motion_count;
}

static void button(void *data, struct wl_pointer *pointer, uint32_t serial, uint32_t time, uint32_t code, uint32_t state) {}
static void axis(void *data, struct wl_pointer *pointer, uint32_t time, uint32_t axis, wl_fixed_t value) {}
static const struct wl_pointer_listener pointer_listener = {
    .enter = enter, .leave = leave, .motion = motion, .button = button, .axis = axis,
};

static void relative(void *data, struct zwp_relative_pointer_v1 *ptr, uint32_t hi, uint32_t lo,
                     wl_fixed_t dx, wl_fixed_t dy, wl_fixed_t ux, wl_fixed_t uy)
{
    if (dx || dy) {
        ++relative_count;
    }
}

static const struct zwp_relative_pointer_v1_listener relative_listener = {relative};

static void locked(void *data, struct zwp_locked_pointer_v1 *ptr) { ++lock_count; }
static void unlocked(void *data, struct zwp_locked_pointer_v1 *ptr) {}
static const struct zwp_locked_pointer_v1_listener locked_listener = {locked, unlocked};

static void confined(void *data, struct zwp_confined_pointer_v1 *ptr) { ++confine_count; }
static void unconfined(void *data, struct zwp_confined_pointer_v1 *ptr) { ++unconfine_count; }
static const struct zwp_confined_pointer_v1_listener confined_listener = {confined, unconfined};

static void move_absolute(int x, int y)
{
    org_kde_kwin_fake_input_pointer_motion_absolute(outer.fake, wl_fixed_from_int(x), wl_fixed_from_int(y));
}

static void move_relative(void)
{
    org_kde_kwin_fake_input_pointer_motion(outer.fake, wl_fixed_from_int(8), wl_fixed_from_int(5));
}

static void right_control(void)
{
    org_kde_kwin_fake_input_keyboard_key(outer.fake, KEY_RIGHTCTRL, WL_KEYBOARD_KEY_STATE_PRESSED);
    org_kde_kwin_fake_input_keyboard_key(outer.fake, KEY_RIGHTCTRL, WL_KEYBOARD_KEY_STATE_RELEASED);
}

static void expect_relative(void)
{
    const unsigned before = relative_count;
    settle();
    move_relative();
    WAIT(relative_count > before);
}

static void expect_desktop_motion(int x, int y)
{
    settle();
    const unsigned before = motion_count;
    const unsigned before_relative = relative_count;
    move_absolute(x, y);
    move_relative();
    WAIT(motion_count > before);
    settle();
    assert(relative_count == before_relative);
}

int main(int argc, char **argv)
{
    assert(argc == 2);
    setvbuf(stdout, NULL, _IOLBF, 0);
    connect_to(&outer, "capture-parent");
    assert(outer.fake);
    org_kde_kwin_fake_input_authenticate(outer.fake, "capture fixture", "private regression session");
    assert(wl_display_roundtrip(outer.display) >= 0);
    puts("READY: parent input seeded");

    connect_to(&inner, argv[1]);
    assert(inner.constraints && inner.relative);
    struct wl_pointer *pointer = wl_seat_get_pointer(inner.seat);
    wl_pointer_add_listener(pointer, &pointer_listener, NULL);
    struct zwp_relative_pointer_v1 *relative_pointer =
        zwp_relative_pointer_manager_v1_get_relative_pointer(inner.relative, pointer);
    zwp_relative_pointer_v1_add_listener(relative_pointer, &relative_listener, NULL);
    struct window first = {0}, second = {0}, cover = {0};
    map_fullscreen(&inner, &first);
    move_absolute(180, 160);
    WAIT(pointer_focus == first.surface);

    expect_desktop_motion(220, 180);
    puts("PASS: desktop gets absolute motion without outer capture");

    right_control();
    expect_relative();
    right_control();
    expect_desktop_motion(200, 180);
    puts("PASS: manual Right Control toggles outer lock");

    struct wl_region *outside = wl_compositor_create_region(inner.compositor);
    wl_region_add(outside, 0, 0, 1, 1);
    struct zwp_locked_pointer_v1 *lock = zwp_pointer_constraints_v1_lock_pointer(
        inner.constraints, first.surface, pointer, outside, ZWP_POINTER_CONSTRAINTS_V1_LIFETIME_PERSISTENT);
    zwp_locked_pointer_v1_add_listener(lock, &locked_listener, NULL);
    wl_region_destroy(outside);
    wl_surface_commit(first.surface);
    expect_desktop_motion(230, 190);
    assert(lock_count == 0);
    puts("PASS: inactive child lock request leaves desktop motion alone");

    zwp_locked_pointer_v1_set_region(lock, NULL);
    wl_surface_commit(first.surface);
    WAIT(lock_count == 1);
    unsigned before_motion = motion_count;
    expect_relative();
    assert(motion_count == before_motion);
    zwp_locked_pointer_v1_destroy(lock);
    wl_surface_commit(first.surface);
    expect_desktop_motion(260, 210);
    puts("PASS: active child lock relays relative motion and destruction restores desktop motion");

    struct zwp_confined_pointer_v1 *confine = zwp_pointer_constraints_v1_confine_pointer(
        inner.constraints, first.surface, pointer, NULL, ZWP_POINTER_CONSTRAINTS_V1_LIFETIME_PERSISTENT);
    zwp_confined_pointer_v1_add_listener(confine, &confined_listener, NULL);
    wl_surface_commit(first.surface);
    WAIT(confine_count == 1);
    expect_relative();
    map_fullscreen(&inner, &second);
    WAIT(unconfine_count == 1 && pointer_focus == second.surface);
    expect_desktop_motion(290, 230);
    puts("PASS: inner focus loss releases outer capture for a persistent confinement");

    close_window(&second);
    WAIT(confine_count == 2 && pointer_focus == first.surface);
    expect_relative();
    map_fullscreen(&outer, &cover);
    settle();
    const unsigned before_cover = relative_count;
    move_relative();
    settle();
    assert(relative_count == before_cover && unconfine_count == 1);
    close_window(&cover);
    expect_relative();
    puts("PASS: outer focus loss stops relay and reentry reacquires");

    right_control();
    expect_desktop_motion(310, 240);
    assert(unconfine_count == 1);
    puts("PASS: persistent reacquire and manual escape while the child remains confined");

    zwp_confined_pointer_v1_destroy(confine);
    wl_surface_commit(first.surface);
    close_window(&first);
    wl_display_disconnect(inner.display);
    wl_display_disconnect(outer.display);
    return 0;
}

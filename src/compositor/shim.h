#ifndef KAIRO_COMPOSITOR_SHIM_H
#define KAIRO_COMPOSITOR_SHIM_H

#include <stdbool.h>
#include <wlr/types/wlr_output.h>
#include <wlr/types/wlr_output_layout.h>
#include <wlr/types/wlr_xdg_shell.h>
#include <wlr/types/wlr_input_device.h>
#include <wlr/types/wlr_keyboard.h>

struct wlr_xdg_toplevel *kairo_xdg_toplevel(struct wlr_xdg_surface *surface);
bool kairo_xdg_is_toplevel(struct wlr_xdg_surface *surface);
const char *kairo_xdg_app_id(struct wlr_xdg_surface *surface);
const char *kairo_xdg_title(struct wlr_xdg_surface *surface);
struct wlr_keyboard *kairo_device_keyboard(struct wlr_input_device *device);
bool kairo_output_layout_box(struct wlr_output_layout *layout, int *x, int *y,
		int *width, int *height);
const char *kairo_output_name(struct wlr_output *output);

#endif

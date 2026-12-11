// Prints the globals a compositor advertises, one "name version" per line.
//
// The smoke suite used to shell out to `wayland-info` for this, but that comes
// from the wayland-utils package, which is not installed everywhere (it is
// absent on the CI runner image). Listing the registry directly needs nothing
// beyond libwayland-client, which the test clients already link.

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wayland-client.h>

static void registry_global(void *data, struct wl_registry *registry,
                            uint32_t name, const char *interface,
                            uint32_t version) {
	(void)data;
	(void)registry;
	(void)name;
	printf("%s %u\n", interface, version);
}

static void registry_global_remove(void *data, struct wl_registry *registry,
                                   uint32_t name) {
	(void)data;
	(void)registry;
	(void)name;
}

static const struct wl_registry_listener registry_listener = {
	.global = registry_global,
	.global_remove = registry_global_remove,
};

int main(void) {
	struct wl_display *display = wl_display_connect(NULL);
	if (!display) {
		fprintf(stderr, "cannot connect to the compositor\n");
		return 1;
	}
	struct wl_registry *registry = wl_display_get_registry(display);
	if (!registry) {
		fprintf(stderr, "cannot get the registry\n");
		wl_display_disconnect(display);
		return 1;
	}
	wl_registry_add_listener(registry, &registry_listener, NULL);
	if (wl_display_roundtrip(display) < 0) {
		fprintf(stderr, "roundtrip failed\n");
		wl_registry_destroy(registry);
		wl_display_disconnect(display);
		return 1;
	}
	wl_registry_destroy(registry);
	wl_display_disconnect(display);
	return 0;
}

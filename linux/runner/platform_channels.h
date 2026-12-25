#ifndef RMOBL_PLATFORM_CHANNELS_H_
#define RMOBL_PLATFORM_CHANNELS_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// The channels VoiceAudio.kt, UsbSerial.kt and IdentityStore.kt serve on
// Android: audio, USB serial, and the file chooser for importing an identity. Linux keeps the identity itself
// in Dart.
typedef struct _PlatformChannels PlatformChannels;

PlatformChannels* platform_channels_new(FlBinaryMessenger* messenger,
                                        GtkWindow* window);
void platform_channels_free(PlatformChannels* channels);

#endif  // RMOBL_PLATFORM_CHANNELS_H_

#include "platform_channels.h"

#include <glib/gstdio.h>

#include <cstring>
#include <functional>
#include <memory>

#include "audio/voice_audio.h"

namespace {

constexpr goffset kFileLimit = 64 * 1024 * 1024;

// Runs work on the main thread.
void Post(std::function<void()> work) {
  g_idle_add_full(
      G_PRIORITY_DEFAULT,
      [](gpointer data) -> gboolean {
        (*static_cast<std::function<void()>*>(data))();
        return G_SOURCE_REMOVE;
      },
      new std::function<void()>(std::move(work)),
      [](gpointer data) {
        delete static_cast<std::function<void()>*>(data);
      });
}

void Respond(FlMethodCall* call, FlValue* result) {
  fl_method_call_respond_success(call, result, nullptr);
}

void RespondError(FlMethodCall* call, const char* code, const char* message) {
  fl_method_call_respond_error(call, code, message, nullptr, nullptr);
}

void RespondBool(FlMethodCall* call, bool value) {
  g_autoptr(FlValue) result = fl_value_new_bool(value);
  Respond(call, result);
}

}  // namespace

struct _PlatformChannels {
  VoiceAudio audio;
  FlMethodChannel* methods = nullptr;
  FlEventChannel* frames = nullptr;
  FlMethodChannel* identity = nullptr;
  GtkWindow* window = nullptr;
  FlMethodCall* picking = nullptr;
  GtkFileChooserNative* chooser = nullptr;
  // Which capture posted events belong to, so that late ones are dropped.
  int capture = 0;
  // Posted work does nothing once the channels are gone.
  std::shared_ptr<bool> alive = std::make_shared<bool>(true);
};

static void start_capture(PlatformChannels* self) {
  const int id = ++self->capture;
  const std::shared_ptr<bool> alive = self->alive;
  auto current = [self, alive, id] { return *alive && self->capture == id; };
  auto fail = [self, current](const char* message) {
    Post([self, current, message] {
      if (!current()) return;
      fl_event_channel_send_error(self->frames, "microphone", message, nullptr,
                                  nullptr, nullptr);
    });
  };
  const bool started = self->audio.StartCapture(
      [self, current](VoiceAudio::Frame frame) {
        Post([self, current, frame] {
          if (!current()) return;
          g_autoptr(FlValue) value =
              fl_value_new_uint8_list(frame.data(), frame.size());
          fl_event_channel_send(self->frames, value, nullptr, nullptr);
        });
      },
      [fail] { fail("Microphone read failed"); });
  if (!started) fail("Could not start the microphone");
}

static void audio_method(FlMethodChannel* channel, FlMethodCall* call,
                         gpointer data) {
  PlatformChannels* self = static_cast<PlatformChannels*>(data);
  const gchar* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);

  // Desktop systems grant the microphone without asking.
  if (strcmp(method, "hasPermission") == 0 ||
      strcmp(method, "requestPermission") == 0) {
    RespondBool(call, true);
    return;
  }
  if (strcmp(method, "playbackStart") == 0) {
    if (self->audio.StartPlayback()) {
      Respond(call, nullptr);
    } else {
      RespondError(call, "speaker", "Could not start playback");
    }
    return;
  }
  if (strcmp(method, "playbackFinish") == 0) {
    g_object_ref(call);
    const std::shared_ptr<FlMethodCall> held(
        call, [](FlMethodCall* done) { g_object_unref(done); });
    self->audio.Finish([held](bool complete) {
      Post([held, complete] { RespondBool(held.get(), complete); });
    });
    return;
  }

  if (strcmp(method, "playbackWrite") == 0) {
    if (args != nullptr &&
        fl_value_get_type(args) == FL_VALUE_TYPE_UINT8_LIST) {
      const uint8_t* bytes = fl_value_get_uint8_list(args);
      self->audio.Write(
          VoiceAudio::Frame(bytes, bytes + fl_value_get_length(args)));
    }
  } else if (strcmp(method, "playbackStop") == 0) {
    self->audio.StopPlayback();
  } else if (strcmp(method, "ringStart") == 0) {
    self->audio.Ring();
  } else if (strcmp(method, "ringBackStart") == 0) {
    self->audio.RingBack();
  } else if (strcmp(method, "ringStop") == 0) {
    self->audio.StopRinging();
  } else if (strcmp(method, "callStart") != 0 &&
             strcmp(method, "callSpeaker") != 0 &&
             strcmp(method, "callEnd") != 0) {
    // The system chooses where call audio goes, so those three do nothing.
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  Respond(call, nullptr);
}

static FlMethodErrorResponse* listen_frames(FlEventChannel* channel,
                                            FlValue* args, gpointer data) {
  start_capture(static_cast<PlatformChannels*>(data));
  return nullptr;
}

static FlMethodErrorResponse* cancel_frames(FlEventChannel* channel,
                                            FlValue* args, gpointer data) {
  PlatformChannels* self = static_cast<PlatformChannels*>(data);
  ++self->capture;
  self->audio.StopCapture();
  return nullptr;
}

static void send_chosen(FlMethodCall* call, const char* path) {
  GStatBuf info;
  if (g_stat(path, &info) != 0 || info.st_size > kFileLimit) {
    RespondError(call, "identity", "The file cannot be read or is too large");
    return;
  }
  g_autofree gchar* contents = nullptr;
  gsize length = 0;
  g_autoptr(GError) error = nullptr;
  if (!g_file_get_contents(path, &contents, &length, &error)) {
    RespondError(call, "identity", error->message);
    return;
  }
  g_autoptr(FlValue) result = fl_value_new_uint8_list(
      reinterpret_cast<const uint8_t*>(contents), length);
  Respond(call, result);
}

static void chosen(GtkNativeDialog* dialog, gint response, gpointer data) {
  PlatformChannels* self = static_cast<PlatformChannels*>(data);
  g_autofree gchar* path =
      response == GTK_RESPONSE_ACCEPT
          ? gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog))
          : nullptr;
  if (path == nullptr) {
    Respond(self->picking, nullptr);
  } else {
    send_chosen(self->picking, path);
  }
  g_clear_object(&self->picking);
  g_clear_object(&self->chooser);
}

static void identity_method(FlMethodChannel* channel, FlMethodCall* call,
                            gpointer data) {
  PlatformChannels* self = static_cast<PlatformChannels*>(data);
  if (strcmp(fl_method_call_get_name(call), "pick") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
  } else if (self->picking != nullptr) {
    RespondError(call, "busy", "A file is already being chosen");
  } else {
    self->picking = FL_METHOD_CALL(g_object_ref(call));
    self->chooser = gtk_file_chooser_native_new(
        "Choose an identity", self->window, GTK_FILE_CHOOSER_ACTION_OPEN,
        nullptr, nullptr);
    g_signal_connect(self->chooser, "response", G_CALLBACK(chosen), self);
    gtk_native_dialog_show(GTK_NATIVE_DIALOG(self->chooser));
  }
}

PlatformChannels* platform_channels_new(FlBinaryMessenger* messenger,
                                        GtkWindow* window) {
  PlatformChannels* self = new _PlatformChannels();
  self->window = window;
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();

  self->methods = fl_method_channel_new(messenger, "org.gregoire.rmobl/audio",
                                        FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->methods, audio_method, self,
                                            nullptr);
  self->frames = fl_event_channel_new(
      messenger, "org.gregoire.rmobl/audio/capture", FL_METHOD_CODEC(codec));
  fl_event_channel_set_stream_handlers(self->frames, listen_frames,
                                       cancel_frames, self, nullptr);
  self->identity = fl_method_channel_new(
      messenger, "org.gregoire.rmobl/identity", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->identity, identity_method,
                                            self, nullptr);
  return self;
}

void platform_channels_free(PlatformChannels* self) {
  *self->alive = false;
  g_clear_object(&self->methods);
  g_clear_object(&self->frames);
  g_clear_object(&self->identity);
  g_clear_object(&self->picking);
  g_clear_object(&self->chooser);
  delete self;
}

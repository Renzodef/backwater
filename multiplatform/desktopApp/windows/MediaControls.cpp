// The media keys and the media panel of Windows, which Java cannot reach.
// The app calls these functions on one thread. The wishes of Windows arrive on threads of its own.
#include <jni.h>
#include <windows.h>
#include <systemmediatransportcontrolsinterop.h>
#include <memory>
#include <vector>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.h>
#include <winrt/Windows.Storage.Streams.h>

using namespace winrt::Windows::Media;
using namespace winrt::Windows::Storage::Streams;
using winrt::Windows::Foundation::TimeSpan;

namespace {
// The values from 0 to 7 are those of SystemMediaTransportControlsButton.
constexpr jint seek = 100, shuffle = 101, repeat = 102;

struct Player {
    SystemMediaTransportControls controls{nullptr};
    // Never given back: a last wish of Windows may still be on its way when the app leaves.
    jobject listener = nullptr;
    jmethodID request = nullptr;
};

JavaVM* machine = nullptr;

void tell(jobject listener, jmethodID request, jint kind, jlong value) {
    JNIEnv* env = nullptr;
    const bool isNew = machine->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_10) == JNI_EDETACHED;
    if (isNew && machine->AttachCurrentThreadAsDaemon(reinterpret_cast<void**>(&env), nullptr) != JNI_OK) return;
    env->CallVoidMethod(listener, request, kind, value);
    if (env->ExceptionCheck()) env->ExceptionClear();
    if (isNew) machine->DetachCurrentThread();
}

winrt::hstring text(JNIEnv* env, jstring value) {
    const jchar* letters = env->GetStringChars(value, nullptr);
    winrt::hstring result{reinterpret_cast<const wchar_t*>(letters), static_cast<winrt::hstring::size_type>(env->GetStringLength(value))};
    env->ReleaseStringChars(value, letters);
    return result;
}

TimeSpan milliseconds(jlong value) { return std::chrono::milliseconds{value}; }
}  // namespace

extern "C" {

JNIEXPORT jlong JNICALL Java_app_backwater_desktop_NativeControls_open(JNIEnv* env, jclass, jlong window, jobject listener) {
    try {
        env->GetJavaVM(&machine);
        winrt::init_apartment();
        auto player = std::make_unique<Player>();
        const auto interop = winrt::get_activation_factory<SystemMediaTransportControls, ISystemMediaTransportControlsInterop>();
        winrt::check_hresult(interop->GetForWindow(
            reinterpret_cast<HWND>(window), winrt::guid_of<SystemMediaTransportControls>(), winrt::put_abi(player->controls)));
        const jobject kept = env->NewGlobalRef(listener);
        const jmethodID request = env->GetMethodID(env->GetObjectClass(listener), "request", "(IJ)V");
        player->listener = kept;
        player->request = request;

        auto& controls = player->controls;
        controls.IsPlayEnabled(true);
        controls.IsPauseEnabled(true);
        controls.IsStopEnabled(true);
        controls.IsNextEnabled(true);
        controls.IsPreviousEnabled(true);
        controls.ButtonPressed([=](auto&&, const auto& event) { tell(kept, request, static_cast<jint>(event.Button()), 0); });
        controls.PlaybackPositionChangeRequested([=](auto&&, const auto& event) {
            tell(kept, request, seek, std::chrono::duration_cast<std::chrono::milliseconds>(event.RequestedPlaybackPosition()).count());
        });
        controls.ShuffleEnabledChangeRequested([=](auto&&, const auto& event) { tell(kept, request, shuffle, event.RequestedShuffleEnabled()); });
        controls.AutoRepeatModeChangeRequested([=](auto&&, const auto& event) {
            tell(kept, request, repeat, static_cast<jlong>(event.RequestedAutoRepeatMode()));
        });
        controls.IsEnabled(true);
        return reinterpret_cast<jlong>(player.release());
    } catch (const winrt::hresult_error& error) {
        env->ThrowNew(env->FindClass("java/lang/IllegalStateException"), winrt::to_string(error.message()).c_str());
        return 0;
    }
}

JNIEXPORT jboolean JNICALL Java_app_backwater_desktop_NativeControls_song(
    JNIEnv* env, jclass, jlong handle, jstring title, jstring artist, jstring album, jbyteArray cover) {
    try {
        const auto updater = reinterpret_cast<Player*>(handle)->controls.DisplayUpdater();
        updater.ClearAll();
        updater.Type(MediaPlaybackType::Music);
        const auto song = updater.MusicProperties();
        song.Title(text(env, title));
        song.Artist(text(env, artist));
        song.AlbumTitle(text(env, album));
        if (cover != nullptr) {
            std::vector<uint8_t> bytes(static_cast<size_t>(env->GetArrayLength(cover)));
            env->GetByteArrayRegion(cover, 0, static_cast<jsize>(bytes.size()), reinterpret_cast<jbyte*>(bytes.data()));
            const InMemoryRandomAccessStream stream;
            const DataWriter writer{stream};
            writer.WriteBytes(bytes);
            writer.StoreAsync().get();
            writer.DetachStream();
            stream.Seek(0);
            updater.Thumbnail(RandomAccessStreamReference::CreateFromStream(stream));
        }
        updater.Update();
        return JNI_TRUE;
    } catch (const winrt::hresult_error&) {
        // The panel keeps what it had. The music does not depend on it.
        return JNI_FALSE;
    }
}

JNIEXPORT void JNICALL Java_app_backwater_desktop_NativeControls_state(
    JNIEnv*, jclass, jlong handle, jint status, jlong position, jlong duration, jboolean isShuffled, jint repeatMode) {
    try {
        const auto& controls = reinterpret_cast<Player*>(handle)->controls;
        controls.PlaybackStatus(static_cast<MediaPlaybackStatus>(status));
        controls.ShuffleEnabled(isShuffled == JNI_TRUE);
        controls.AutoRepeatMode(static_cast<MediaPlaybackAutoRepeatMode>(repeatMode));
        const SystemMediaTransportControlsTimelineProperties line;
        line.StartTime(milliseconds(0));
        line.MinSeekTime(milliseconds(0));
        line.EndTime(milliseconds(duration));
        line.MaxSeekTime(milliseconds(duration));
        line.Position(milliseconds(position));
        controls.UpdateTimelineProperties(line);
    } catch (const winrt::hresult_error&) {
        // As above.
    }
}

JNIEXPORT void JNICALL Java_app_backwater_desktop_NativeControls_close(JNIEnv*, jclass, jlong handle) {
    const std::unique_ptr<Player> player{reinterpret_cast<Player*>(handle)};
    try {
        player->controls.DisplayUpdater().ClearAll();
        player->controls.IsEnabled(false);
    } catch (const winrt::hresult_error&) {
        // The app is leaving anyway.
    }
}

}  // extern "C"

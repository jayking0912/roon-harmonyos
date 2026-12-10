#include "oh_audio_engine.h"
#include "napi/native_api.h"

#include <memory>

namespace {

std::unique_ptr<roon_ohos::AudioEngine> g_engine;

roon_ohos::AudioEngine& GetEngine() {
    if (!g_engine) {
        g_engine = std::make_unique<roon_ohos::AudioEngine>();
    }
    return *g_engine;
}

napi_value InitEngine(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int32_t rate = 48000;
    int32_t ch = 2;
    int32_t bits = 16;
    if (argc >= 1) napi_get_value_int32(env, args[0], &rate);
    if (argc >= 2) napi_get_value_int32(env, args[1], &ch);
    if (argc >= 3) napi_get_value_int32(env, args[2], &bits);

    bool ok = GetEngine().Init(static_cast<uint32_t>(rate), static_cast<uint8_t>(ch), static_cast<uint8_t>(bits));
    napi_value out;
    napi_get_boolean(env, ok, &out);
    return out;
}

napi_value PushRohaBytes(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    uint32_t epoch = GetEngine().GetStats().epoch;
    if (argc >= 1) {
        bool isArr = false;
        napi_is_arraybuffer(env, args[0], &isArr);
        if (isArr) {
            void* data = nullptr;
            size_t len = 0;
            if (napi_get_arraybuffer_info(env, args[0], &data, &len) == napi_ok && data && len > 0) {
                epoch = GetEngine().PushRohaBytes(static_cast<const uint8_t*>(data), len);
            }
        }
    }
    napi_value out;
    napi_create_uint32(env, epoch, &out);
    return out;
}

napi_value FlushEpoch(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    uint32_t epoch = 1;
    if (argc >= 1) {
        napi_get_value_uint32(env, args[0], &epoch);
    }
    GetEngine().FlushEpoch(epoch);
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value SetPaused(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool paused = false;
    if (argc >= 1) {
        napi_get_value_bool(env, args[0], &paused);
    }
    bool ok = GetEngine().SetPaused(paused);
    napi_value out;
    napi_get_boolean(env, ok, &out);
    return out;
}

napi_value SetVolume(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    double vol = 1.0;
    if (argc >= 1) {
        napi_get_value_double(env, args[0], &vol);
    }
    bool ok = GetEngine().SetVolume(static_cast<float>(vol));
    napi_value out;
    napi_get_boolean(env, ok, &out);
    return out;
}

napi_value GetStats(napi_env env, napi_callback_info) {
    auto st = GetEngine().GetStats();
    napi_value obj;
    napi_create_object(env, &obj);

    auto setU32 = [&](const char* k, uint32_t v) {
        napi_value nv;
        napi_create_uint32(env, v, &nv);
        napi_set_named_property(env, obj, k, nv);
    };
    auto setI32 = [&](const char* k, int32_t v) {
        napi_value nv;
        napi_create_int32(env, v, &nv);
        napi_set_named_property(env, obj, k, nv);
    };
    auto setBool = [&](const char* k, bool v) {
        napi_value nv;
        napi_get_boolean(env, v, &nv);
        napi_set_named_property(env, obj, k, nv);
    };

    setU32("epoch", st.epoch);
    setU32("bufferedMs", st.bufferedMs);
    setU32("underruns", static_cast<uint32_t>(st.underruns));
    setU32("sampleRate", st.sampleRate);
    setU32("channels", st.channels);
    setBool("paused", st.paused);
    setI32("lastInterruptHint", st.lastInterruptHint);
    setI32("deviceChangeReason", st.deviceChangeReason);
    return obj;
}

napi_value DestroyEngine(napi_env env, napi_callback_info) {
    if (g_engine) {
        g_engine->Destroy();
        g_engine.reset();
    }
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

} // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"initEngine", nullptr, InitEngine, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"pushRohaBytes", nullptr, PushRohaBytes, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"flushEpoch", nullptr, FlushEpoch, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setPaused", nullptr, SetPaused, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setVolume", nullptr, SetVolume, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getStats", nullptr, GetStats, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"destroyEngine", nullptr, DestroyEngine, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}
EXTERN_C_END

static napi_module ohRoonAudioModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "oh_roon_audio",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterOhRoonAudioModule(void) {
    napi_module_register(&ohRoonAudioModule);
}

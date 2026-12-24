// Windows companion for a private OpenOL Duo session. No injection or game DLLs.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <winsock2.h>
#include <windows.h>
#include <mmsystem.h>
#include <conio.h>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>
extern "C" {
#include "ol_crypto.h"
#include "ol_transport.h"
}
#include "openol_protocol.h"
#include "duo_voice_audio.h"

using Frame = std::array<int16_t, DV_SAMPLES>;
using StereoFrame = std::array<int16_t, DV_SAMPLES * 2>;
static double seconds() {
    using Clock = std::chrono::steady_clock;
    static const auto start = Clock::now();
    return std::chrono::duration<double>(Clock::now() - start).count();
}

static WAVEFORMATEX pcm_format(WORD channels) {
    WAVEFORMATEX format = {};
    format.wFormatTag = WAVE_FORMAT_PCM;
    format.nChannels = channels;
    format.nSamplesPerSec = DV_SAMPLE_RATE;
    format.wBitsPerSample = 16;
    format.nBlockAlign = channels * 2;
    format.nAvgBytesPerSec = format.nSamplesPerSec * format.nBlockAlign;
    return format;
}

class Capture {
    HWAVEIN input_ = nullptr;
    std::array<WAVEHDR, 8> headers_{};
    std::array<Frame, 8> frames_{};
    size_t next_ = 0;
public:
    ~Capture() {
        if (!input_) return;
        waveInStop(input_);
        waveInReset(input_);
        for (auto &header : headers_)
            if (header.dwFlags & WHDR_PREPARED) waveInUnprepareHeader(input_, &header, sizeof(header));
        waveInClose(input_);
    }
    bool open() {
        auto format = pcm_format(1);
        if (waveInOpen(&input_, WAVE_MAPPER, &format, 0, 0, CALLBACK_NULL) != MMSYSERR_NOERROR) return false;
        for (size_t i = 0; i < headers_.size(); ++i) {
            auto &header = headers_[i];
            header.lpData = reinterpret_cast<LPSTR>(frames_[i].data());
            header.dwBufferLength = DV_PCM_BYTES;
            if (waveInPrepareHeader(input_, &header, sizeof(header)) != MMSYSERR_NOERROR ||
                waveInAddBuffer(input_, &header, sizeof(header)) != MMSYSERR_NOERROR) return false;
        }
        return waveInStart(input_) == MMSYSERR_NOERROR;
    }
    std::string device() const {
        UINT id = 0;
        WAVEINCAPSA caps = {};
        if (waveInGetID(input_, &id) == MMSYSERR_NOERROR && waveInGetDevCapsA(id, &caps, sizeof(caps)) == MMSYSERR_NOERROR)
            return caps.szPname;
        return "Microfone padrao";
    }
    bool read(Frame &frame) {
        auto &header = headers_[next_];
        if (!(header.dwFlags & WHDR_DONE)) return false;
        frame.fill(0);
        size_t count = std::min<size_t>(header.dwBytesRecorded / 2, DV_SAMPLES);
        std::copy_n(frames_[next_].begin(), count, frame.begin());
        header.dwBytesRecorded = 0;
        if (waveInAddBuffer(input_, &header, sizeof(header)) != MMSYSERR_NOERROR)
            throw std::runtime_error("Falha ao ler o microfone.");
        next_ = (next_ + 1) % headers_.size();
        return true;
    }
    void discard() { Frame frame{}; while (read(frame)) {} }
};

class Playback {
    HWAVEOUT output_ = nullptr;
    std::array<WAVEHDR, 6> headers_{};
    std::array<StereoFrame, 6> frames_{};
public:
    ~Playback() {
        if (!output_) return;
        waveOutReset(output_);
        for (auto &header : headers_)
            if (header.dwFlags & WHDR_PREPARED) waveOutUnprepareHeader(output_, &header, sizeof(header));
        waveOutClose(output_);
    }
    bool open() {
        auto format = pcm_format(2);
        if (waveOutOpen(&output_, WAVE_MAPPER, &format, 0, 0, CALLBACK_NULL) != MMSYSERR_NOERROR) return false;
        for (size_t i = 0; i < headers_.size(); ++i) {
            headers_[i].lpData = reinterpret_cast<LPSTR>(frames_[i].data());
            headers_[i].dwBufferLength = sizeof(StereoFrame);
            if (waveOutPrepareHeader(output_, &headers_[i], sizeof(WAVEHDR)) != MMSYSERR_NOERROR) return false;
        }
        return true;
    }
    void play(const StereoFrame &frame) {
        for (size_t i = 0; i < headers_.size(); ++i) {
            if (headers_[i].dwFlags & WHDR_INQUEUE) continue;
            frames_[i] = frame;
            waveOutWrite(output_, &headers_[i], sizeof(WAVEHDR));
            return;
        }
    }
};

// The launcher updates this file locally. Keep the last valid pair if a
// replacement is in progress or a setting is outside the supported range.
struct VoiceMix {
    float input = 1.f;
    float output = 1.f;
    void reload() {
        std::ifstream file("voice-mix.txt");
        int mic, speakers;
        if (file >> mic >> speakers && mic >= 0 && mic <= 200 && speakers >= 0 && speakers <= 200) {
            input = mic / 100.f;
            output = speakers / 100.f;
        }
    }
};

// Short jitter buffer for an unreliable voice stream. Missing frames become
// silence; a long pause resets the buffer rather than replaying stale speech.
class VoicePlayback {
    struct Entry { bool valid = false; uint16_t sequence = 0; StereoFrame audio{}; };
    std::array<Entry, 16> entries_{};
    Playback &output_;
    const VoiceMix &mix_;
    uint16_t expected_ = 0;
    double due_ = 0.0, last_ = 0.0;
    bool playing_ = false;
public:
    VoicePlayback(Playback &output, const VoiceMix &mix) : output_(output), mix_(mix) {}
    void reset() { playing_ = false; for (auto &e : entries_) e.valid = false; }
    void push(const uint8_t *data, int len, double now) {
        if (len != DV_AUDIO_SIZE || !dv_radius(data[3])) return;
        uint16_t seq = dv_read16(data + 1);
        int offset = static_cast<int16_t>(seq - expected_);
        if (!playing_ || now - last_ > 0.20 || offset >= static_cast<int>(entries_.size())) {
            reset();
            playing_ = true;
            expected_ = seq;
            due_ = now + 0.06;
            offset = 0;
        }
        if (offset < 0) return;
        last_ = now;
        auto &entry = entries_[seq % entries_.size()];
        entry.valid = true;
        entry.sequence = seq;
        float gain = data[4] / 255.0f;
        float pan = std::clamp(static_cast<int8_t>(data[5]) / 127.0f, -1.0f, 1.0f);
        float left = gain * std::sqrt((1.0f - pan) * 0.5f);
        float right = gain * std::sqrt((1.0f + pan) * 0.5f);
        for (int i = 0; i < DV_SAMPLES; i++) {
            int16_t sample = static_cast<int16_t>(dv_read16(data + 6 + 2 * i));
            entry.audio[i * 2] = static_cast<int16_t>(sample * left);
            entry.audio[i * 2 + 1] = static_cast<int16_t>(sample * right);
        }
    }
    void update(double now) {
        if (!playing_ || now < due_) return;
        if (now - last_ > 0.20 || now - due_ > 0.10) { reset(); return; }
        StereoFrame silence{};
        auto &entry = entries_[expected_ % entries_.size()];
        if (entry.valid && entry.sequence == expected_) {
            for (auto &sample : entry.audio) sample = dv_scale_sample(sample, mix_.output);
            output_.play(entry.audio);
            entry.valid = false;
        } else output_.play(silence);
        expected_++;
        due_ += 0.02;
    }
};

static std::string clean_name(const std::string &name) {
    std::string out;
    // Same filtering as SRV_HELLO in OpenOL Relay.
    for (size_t i = 0; i < name.size() && i < 32; ++i) {
        unsigned char c = static_cast<unsigned char>(name[i]);
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
            (c >= '0' && c <= '9') || c == '_') out += static_cast<char>(c);
    }
    return out;
}

class VoiceClient {
    SOCKET socket_ = INVALID_SOCKET;
    bool winsock_ = false;
    OlHsClient handshake_{};
    OlConn connection_{};
    uint8_t auth_[OL_HS_AUTH_MAX]{};
    int auth_len_ = 0;
    int state_ = 0; // hello, auth, session
    int linked_ = -1;
    uint32_t player_id_ = 0;
    double next_send_ = 0, started_auth_ = 0, last_rx_ = 0, next_bind_ = 0;
    std::string name_, roster_;
    VoicePlayback &playback_;
    bool follow_only_ = false;
    int follow_result_ = 0;

    void send_inner(const uint8_t *data, int len) {
        if (len <= 0 || len > OL_MAX_DATAGRAM) return;
        uint8_t packet[OL_MAX_DATAGRAM + 1];
        packet[0] = DV_MARKER;
        memcpy(packet + 1, data, len);
        send(socket_, reinterpret_cast<const char *>(packet), len + 1, 0);
    }
    static void send_callback(void *self, const uint8_t *data, int len) {
        static_cast<VoiceClient *>(self)->send_inner(data, len);
    }
    static void receive_callback(void *self, int, uint8_t *data, int len) {
        static_cast<VoiceClient *>(self)->receive(data, len);
    }
    void reset(double now) {
        ol_conn_free(&connection_);
        state_ = 0;
        auth_len_ = 0;
        linked_ = -1;
        player_id_ = 0;
        next_send_ = now;
        playback_.reset();
    }
    void receive(const uint8_t *data, int len) {
        if (follow_only_) {
            if (len == 2 && data[0] == DV_FOLLOW_REPLY) follow_result_ = data[1];
            return;
        }
        if (len == DV_AUDIO_SIZE && data[0] == DV_AUDIO && linked_ == DV_LINKED) {
            playback_.push(data, len, seconds());
        } else if (len >= 7 && data[0] == DV_STATUS) {
            std::string list;
            int offset = 7;
            for (int i = 0; i < data[6]; i++) {
                if (offset >= len) return;
                int count = data[offset++];
                if (count > len - offset) return;
                if (!list.empty()) list += ", ";
                list.append(reinterpret_cast<const char *>(data + offset), count);
                offset += count;
            }
            if (offset != len) return;
            if (linked_ != data[1] || player_id_ != dv_read32(data + 2) || roster_ != list) {
                linked_ = data[1];
                player_id_ = dv_read32(data + 2);
                roster_ = list;
                if (linked_ == DV_LINKED) std::cout << "Voz vinculada a " << name_ << ".\n";
                else {
                    playback_.reset();
                    std::cout << "Aguardando seu jogador no Outlast (" << name_ << ").";
                    if (!roster_.empty()) std::cout << " Jogadores: " << roster_ << ".";
                    if (linked_ == DV_AMBIGUOUS || linked_ == DV_ALREADY_LINKED) std::cout << " Nome duplicado ou ja vinculado.";
                    std::cout << " Pressione N nesta janela para corrigir o nome.\n";
                }
            }
        }
    }
    void process_packet(const uint8_t *data, int len, double now) {
        if (len < 2 || data[0] != DV_MARKER) return;
        ++data; --len;
        if (state_ == 0 && len == OL_HS_CHALLENGE_BYTES && data[0] == OL_HS_CHALLENGE) {
            auth_len_ = ol_hs_client_auth(&handshake_, data, len, "PUBLIC", "", OL_ROLE_PLAYER, nullptr, auth_);
            if (auth_len_ > 0) {
                state_ = 1;
                started_auth_ = now;
                next_send_ = now;
            }
        } else if (state_ == 1 && data[0] == OL_HS_RESULT) {
            uint8_t msg[OL_HS_RESULT_MAX];
            int n = ol_hs_client_result(&handshake_, data, len, msg);
            if (n == 9 && msg[0] == DV_READY) {
                uint64_t id = 0;
                for (int i = 0; i < 8; ++i) id |= static_cast<uint64_t>(msg[1 + i]) << (8 * i);
                if (!id) return;
                ol_conn_reset(&connection_, id);
                ol_conn_set_keys(&connection_, handshake_.c2s_key, handshake_.s2c_key);
                state_ = 2;
                last_rx_ = now;
                next_bind_ = now;
                if (!follow_only_) std::cout << "Conexao de voz criptografada pronta.\n";
            } else if (n == 1 && msg[0] == DV_REFUSED) {
                std::cout << "Relay de voz ocupado ou indisponivel. Tentando novamente.\n";
                reset(now + 3.0);
            }
        } else if (state_ == 2 && data[0] == OL_MAGIC) {
            if (ol_conn_on_datagram(&connection_, now, data, len, receive_callback, this)) last_rx_ = now;
        }
    }
public:
    explicit VoiceClient(VoicePlayback &playback, bool follow_only = false)
        : playback_(playback), follow_only_(follow_only) {}
    int follow_result() const { return follow_result_; }
    ~VoiceClient() {
        if (state_ == 2) {
            uint8_t bye = DV_BYE;
            ol_conn_send(&connection_, OL_LANE_STATE, &bye, 1);
            ol_conn_flush(&connection_, seconds(), send_callback, this);
        }
        ol_conn_free(&connection_);
        if (socket_ != INVALID_SOCKET) closesocket(socket_);
        if (winsock_) WSACleanup();
    }
    bool open() {
        WSADATA wsa;
        if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) return false;
        winsock_ = true;
        socket_ = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        if (socket_ == INVALID_SOCKET) return false;
        sockaddr_in addr{};
        addr.sin_family = AF_INET;
        addr.sin_port = htons(7777);
        addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        u_long mode = 1;
        return connect(socket_, reinterpret_cast<sockaddr *>(&addr), sizeof(addr)) == 0 &&
               ioctlsocket(socket_, FIONBIO, &mode) == 0;
    }
    void set_name(const std::string &name) { name_ = name; linked_ = -1; next_bind_ = 0; playback_.reset(); }
    void update(double now) {
        uint8_t packet[OL_MAX_DATAGRAM + 1];
        for (int i = 0; i < 64; i++) {
            int len = recv(socket_, reinterpret_cast<char *>(packet), sizeof(packet), 0);
            if (len <= 0) break;
            process_packet(packet, len, now);
        }
        if (state_ == 2 && now - last_rx_ > 6.0) {
            std::cout << "Conexao de voz perdida; reconectando.\n";
            reset(now);
        }
        if (state_ == 1 && now - started_auth_ > 5.0) reset(now);
        if (state_ == 0 && now >= next_send_) {
            uint8_t hello[OL_HS_HELLO_BYTES];
            ol_hs_client_hello(hello);
            send_inner(hello, sizeof(hello));
            next_send_ = now + 1.0;
        } else if (state_ == 1 && now >= next_send_) {
            send_inner(auth_, auth_len_);
            next_send_ = now + 1.0;
        } else if (state_ == 2) {
            if (now >= next_bind_) {
                uint8_t bind[34] = {static_cast<uint8_t>(follow_only_ ? DV_FOLLOW : DV_BIND),
                                    static_cast<uint8_t>(name_.size())};
                memcpy(bind + 2, name_.data(), name_.size());
                ol_conn_send(&connection_, follow_only_ ? OL_LANE_RELIABLE : OL_LANE_STATE,
                             bind, 2 + static_cast<int>(name_.size()));
                next_bind_ = now + (follow_only_ ? 60.0 : 1.0);
            }
            ol_conn_flush(&connection_, now, send_callback, this);
        }
        playback_.update(now);
    }
    void frame(const Frame &samples, uint16_t seq, unsigned level) {
        if (state_ != 2 || linked_ != DV_LINKED || !level) return;
        uint8_t packet[DV_FRAME_SIZE] = {DV_FRAME, 0, 0, static_cast<uint8_t>(level)};
        dv_write16(packet + 1, seq);
        for (int i = 0; i < DV_SAMPLES; i++) dv_write16(packet + 4 + i * 2, static_cast<uint16_t>(samples[i]));
        ol_conn_send(&connection_, OL_LANE_STATE, packet, sizeof(packet));
    }
};

struct Profile { std::string device, nick; DvCalibration calibration{}; };
static bool load_profile(Profile &p) {
    std::ifstream file("voice-profile-v2.txt");
    if (!file) file.open("voice-profile.txt");
    std::string version;
    if (!std::getline(file, version) || !std::getline(file, p.device) ||
        !std::getline(file, p.nick)) return false;
    auto &c = p.calibration;
    if (version == "OpenOLVoice 1") {
        float whisper, shout;
        file >> c.ambient >> whisper >> c.normal >> shout;
        c.manual = 0.f;
    } else if (version == "OpenOLVoice 2") {
        file >> c.ambient >> c.normal >> c.manual;
    } else return false;
    p.nick = clean_name(p.nick);
    return file && !p.nick.empty() && dv_calibration_valid(&p.calibration);
}

static void save_profile(const Profile &p) {
    std::ofstream file("voice-profile.tmp", std::ios::trunc);
    file << "OpenOLVoice 2\n" << p.device << '\n' << p.nick << '\n' << p.calibration.ambient << ' '
         << p.calibration.normal << ' ' << p.calibration.manual << '\n';
    file.close();
    if (!file || !MoveFileExA("voice-profile.tmp", "voice-profile-v2.txt", MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))
        std::cout << "Nao foi possivel salvar a calibracao.\n";
}

static void show_threshold(const DvCalibration &c) {
    std::cout << "Limiar " << (c.manual == 0.f ? "automatico" : "manual") << ": "
              << dv_threshold(&c) << " dBFS | ambiente: " << c.ambient << " | voz: " << c.normal << '\n';
}

static void change_threshold(Profile &profile) {
    show_threshold(profile.calibration);
    std::cout << "Digite o limiar de -90 a -1 dBFS (ex.: -40), A para automatico ou ENTER para manter: ";
    std::string value;
    if (!std::getline(std::cin, value) || value.empty()) return;
    float threshold = 0.f;
    if (value != "a" && value != "A") {
        std::replace(value.begin(), value.end(), ',', '.');
        std::istringstream number(value);
        char extra;
        if (!(number >> threshold) || (number >> extra) || !(threshold >= -90.f && threshold <= -1.f)) {
            std::cout << "Valor invalido. Use um numero entre -90 e -1 dBFS.\n";
            return;
        }
    }
    profile.calibration.manual = threshold;
    save_profile(profile);
    show_threshold(profile.calibration);
}

static std::string ask_name(const std::string &suggested) {
    for (;;) {
        std::cout << "Seu nome Steam no Outlast";
        if (!suggested.empty()) std::cout << " (ENTER para " << suggested << ")";
        std::cout << ": ";
        std::string line;
        if (!std::getline(std::cin, line)) throw std::runtime_error("Entrada encerrada.");
        std::string name = clean_name(line.empty() ? suggested : line);
        if (!name.empty()) return name;
    }
}

static float measure(Capture &input, const char *prompt, double duration, float percentile) {
    std::cout << prompt << " Pressione ENTER para iniciar.\n";
    std::string ignored;
    if (!std::getline(std::cin, ignored)) throw std::runtime_error("Entrada encerrada.");
    input.discard();
    std::cout << "Capturando por " << duration << " segundos...\n";
    std::vector<float> levels;
    DvFilter filter{};
    double end = seconds() + duration;
    size_t clipped = 0, samples = 0;
    while (seconds() < end) {
        Frame frame{};
        if (!input.read(frame)) { Sleep(3); continue; }
        for (int16_t sample : frame) if (sample >= 32700 || sample <= -32700) clipped++;
        samples += frame.size();
        dv_filter_frame(&filter, frame.data());
        levels.push_back(dv_dbfs(frame.data()));
    }
    if (levels.size() < 50) throw std::runtime_error("O microfone nao forneceu audio suficiente.");
    if (clipped > samples / 100) throw std::runtime_error("Microfone saturado. Reduza o ganho no Windows.");
    std::sort(levels.begin(), levels.end());
    return levels[static_cast<size_t>((levels.size() - 1) * percentile)];
}

static bool calibrate(Capture &input, Profile &profile) {
    for (;;) {
        std::cout << "\nCalibracao local. Nenhum audio e enviado durante esta etapa.\n";
        try {
            DvCalibration c{};
            c.ambient = measure(input, "1/2 - Fique em silencio para medir o ambiente.", 5, 0.90f);
            c.normal = measure(input, "2/2 - Fale normalmente, como durante a partida.", 4, 0.80f);
            std::cout << "Niveis dBFS: ambiente " << c.ambient << ", voz " << c.normal << ".\n";
            if (dv_calibration_valid(&c)) {
                if (profile.device == input.device()) c.manual = profile.calibration.manual;
                profile.calibration = c;
                profile.device = input.device();
                save_profile(profile);
                std::cout << "Calibracao concluida.\n";
                return true;
            }
            std::cout << "Niveis muito parecidos. Ajuste o ganho/ruido do microfone e tente novamente.\n";
        } catch (const std::exception &error) { std::cout << error.what() << '\n'; }
        std::cout << "ENTER para repetir, Q para sair da voz: ";
        std::string response;
        if (!std::getline(std::cin, response) || response == "q" || response == "Q") return false;
    }
}

int main(int argc, char **argv) {
    if (argc == 2 && std::string(argv[1]) == "--follow") {
        // Use the same local transport as voice, with no audio devices opened.
        const char *nick = std::getenv("OPENOL_DUO_NAME");
        if (!nick || !*nick || clean_name(nick) != nick) return DV_FOLLOW_NO_PLAYER;
        Playback output;
        VoiceMix mix;
        VoicePlayback jitter(output, mix);
        VoiceClient client(jitter, true);
        if (!client.open()) return 9;
        client.set_name(nick);
        const double until = seconds() + 6.0;
        while (seconds() < until && !client.follow_result()) {
            client.update(seconds());
            Sleep(10);
        }
        return client.follow_result() ? client.follow_result() : 9;
    }
    if (argc == 2 && std::string(argv[1]) == "--check-audio") {
        auto input = pcm_format(1), output = pcm_format(2);
        MMRESULT mic = waveInOpen(nullptr, WAVE_MAPPER, &input, 0, 0, WAVE_FORMAT_QUERY);
        MMRESULT speakers = waveOutOpen(nullptr, WAVE_MAPPER, &output, 0, 0, WAVE_FORMAT_QUERY);
        std::cout << "Microphone format: " << mic << "; speaker format: " << speakers << " (0 = supported)\n";
        return mic == MMSYSERR_NOERROR && speakers == MMSYSERR_NOERROR ? 0 : 1;
    }
    if (argc == 2 && std::string(argv[1]) == "--help") {
        std::cout << "OpenOL Duo voice companion. Run without arguments for microphone calibration and voice.\n"
                  << "--check-audio: check default audio formats without recording.\n"
                  << "--follow: request the partner's world for OPENOL_DUO_NAME without opening audio.\n";
        return 0;
    }
    SetConsoleTitleA("OpenOL Duo - Voz por proximidade");
    std::cout << "OpenOL Duo | voz por proximidade\n"
              << "Ativacao automatica por volume. F8 alterna entre mudo e ativo.\n"
              << "Nesta janela: T ajusta o limiar, C recalibra, N altera nome, Q fecha a voz.\n"
              << "Use fones para evitar retorno.\n";
    try {
        Capture input;
        Playback output;
        if (!input.open() || !output.open()) throw std::runtime_error("Nao foi possivel abrir o microfone ou a saida de audio padrao do Windows.");
        Profile profile;
        bool loaded = load_profile(profile);
        if (!loaded) {
            const char *suggested = std::getenv("OPENOL_VOICE_NAME");
            profile.nick = ask_name(suggested ? clean_name(suggested) : "");
        }
        std::cout << "Microfone: " << input.device() << " | jogador: " << profile.nick << '\n';
        if (!loaded || profile.device != input.device()) {
            if (!calibrate(input, profile)) return 0;
        }
        VoiceMix mix;
        VoicePlayback jitter(output, mix);
        VoiceClient voice(jitter);
        if (!voice.open()) throw std::runtime_error("Nao foi possivel abrir a conexao local de voz.");
        voice.set_name(profile.nick);
        show_threshold(profile.calibration);
        std::cout << "Voz ativa. Aguardando relay e seu jogador no Outlast.\n";
        bool muted = false, f8_before = false;
        DvGate gate{};
        DvFilter filter{};
        uint16_t sequence = 0;
        unsigned displayed_level = 0;
        double next_display = 0.0, next_mix = 0.0;
        while (true) {
            const double now = seconds();
            if (now >= next_mix) {
                mix.reload();
                next_mix = now + 0.2;
            }
            bool f8 = (GetAsyncKeyState(VK_F8) & 0x8000) != 0;
            if (f8 && !f8_before) {
                muted = !muted;
                input.discard();
                gate = {};
                filter = {};
                std::cout << (muted ? "MICROFONE MUDO\n" : "VOZ AUTOMATICA ATIVA\n");
            }
            f8_before = f8;
            if (_kbhit()) {
                int key = _getch();
                if (key == 'q' || key == 'Q') break;
                if (key == 'c' || key == 'C' || key == 'n' || key == 'N' || key == 't' || key == 'T') {
                    if (key == 't' || key == 'T') {
                        change_threshold(profile);
                    } else if (key == 'c' || key == 'C') {
                        if (!calibrate(input, profile)) break;
                        show_threshold(profile.calibration);
                    } else {
                        profile.nick = ask_name(profile.nick);
                        save_profile(profile);
                        voice.set_name(profile.nick);
                    }
                    input.discard();
                    gate = {};
                    filter = {};
                    std::cout << (muted ? "MICROFONE MUDO\n" : "VOZ AUTOMATICA ATIVA\n");
                }
            }
            Frame frame{};
            if (input.read(frame)) {
                ++sequence;
                dv_filter_frame(&filter, frame.data());
                if (!muted && mix.input > 0.f) {
                    const float db = dv_dbfs(frame.data());
                    unsigned level = dv_gate(&gate, dv_classify(&profile.calibration, db));
                    if (level) {
                        for (auto &sample : frame) sample = dv_scale_sample(sample, mix.input);
                        voice.frame(frame, sequence, level);
                    }
                    if (level != displayed_level && seconds() >= next_display) {
                        static const char *labels[] = {"silencio", "sussurro", "normal", "voz alta", "grito"};
                        std::cout << "Ruido: " << labels[level] << " (" << (int)db << " dBFS) | alcance: " << dv_radius(level) / 100.f << " m\n";
                        displayed_level = level;
                        next_display = seconds() + 0.75;
                    }
                }
            }
            voice.update(seconds());
            Sleep(2);
        }
        return 0;
    } catch (const std::exception &error) {
        std::cerr << "ERRO: " << error.what() << "\nPressione ENTER para fechar a voz.\n";
        std::string ignored;
        std::getline(std::cin, ignored);
        return 1;
    }
}

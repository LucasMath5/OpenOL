#define OPENOL_EMBEDDED
#include "../server.c"
#include "../duo_voice_audio.h"

#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %d: %s\n", __LINE__, #c); exit(1); } } while (0)

static void calibration_and_spatial(void) {
    CHECK(dv_scale_sample(14000, 0.f) == 0);
    CHECK(dv_scale_sample(-14000, 0.5f) == -7000);
    CHECK(dv_scale_sample(14000, 1.f) == 14000);
    CHECK(dv_scale_sample(14000, 2.f) == 28000);
    CHECK(dv_scale_sample(20000, 2.f) == 32767);
    CHECK(dv_scale_sample(-20000, 2.f) == -32768);
    DvCalibration c = {-65.f, -22.f, 0.f};
    CHECK(dv_calibration_valid(&c));
    CHECK(!dv_calibration_valid(&(DvCalibration){-40.f, -35.f, 0.f}));
    CHECK(dv_threshold(&c) == -40.f);
    CHECK(dv_classify(&c, -40.1f) == 0 && dv_classify(&c, -40.f) == 1);
    DvCalibration noisy = {-35.f, -25.f, 0.f};
    CHECK(dv_threshold(&noisy) == -29.f);
    CHECK(dv_classify(&noisy, -35.f) == 0 && dv_classify(&noisy, -25.f) == 2);
    c.manual = -30.f;
    CHECK(dv_classify(&c, -36.f) == 0 && dv_classify(&c, -30.f) == 1);
    c.manual = -50.f;
    CHECK(dv_classify(&c, -45.f) == 1 && dv_classify(&c, -22.f) == 2);
    c.manual = -91.f;
    CHECK(!dv_calibration_valid(&c));
    c.manual = 0.f;
    CHECK(dv_classify(&c, -65.f) == 0 && dv_classify(&c, -36.f) == 1);
    CHECK(dv_classify(&c, -22.f) == 2 && dv_classify(&c, -13.f) == 3 && dv_classify(&c, -8.f) == 4);
    int16_t frame[DV_SAMPLES];
    for (int i = 0; i < DV_SAMPLES; i++) frame[i] = (i % 2 ? 3277 : -3277);
    CHECK(fabsf(dv_dbfs(frame) + 20.f) < 0.1f);
    memset(frame, 0, sizeof(frame));
    CHECK(dv_dbfs(frame) == -100.f);
    DvGate gate = {0};
    CHECK(dv_gate(&gate, 4) == 0); // isolated click
    CHECK(dv_gate(&gate, 0) == 0);
    CHECK(dv_gate(&gate, 1) == 0 && dv_gate(&gate, 2) == 2);
    CHECK(dv_gate(&gate, 0) == 2 && dv_gate(&gate, 0) == 2 && dv_gate(&gate, 0) == 0);
    float listener[3] = {0}, source[3] = {0, 100, 0};
    uint8_t gain; int8_t pan;
    CHECK(dv_spatial(source, listener, 0, 2, &gain, &pan) && gain == 255 && pan == 127);
    CHECK(dv_spatial(source, listener, 32768, 2, &gain, &pan) && pan == -127);
    source[1] = 200;
    CHECK(!dv_spatial(source, listener, 0, 1, &gain, &pan));
    source[1] = 400;
    CHECK(dv_spatial(source, listener, 0, 2, &gain, &pan) && gain > 0 && gain < 255);
    source[1] = 2500;
    CHECK(!dv_spatial(source, listener, 0, 4, &gain, &pan));
}

typedef struct {
    Server *server;
    Addr addr;
    sock_t sock;
    OlConn conn;
    int status, audio_count, follow_result;
    uint8_t audio[DV_AUDIO_SIZE];
} TestClient;

static sock_t bind_socket(Addr *addr) {
    sock_t sock = socket(AF_INET, SOCK_DGRAM, 0);
    CHECK(sock != INVALID_SOCK);
    memset(addr, 0, sizeof(*addr));
    addr->sa.sin_family = AF_INET;
    addr->sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    CHECK(bind(sock, (const struct sockaddr *)&addr->sa, sizeof(addr->sa)) == 0);
    socklen_t n = sizeof(addr->sa);
    CHECK(getsockname(sock, (struct sockaddr *)&addr->sa, &n) == 0);
    return sock;
}

static int read_udp(TestClient *c, uint8_t *packet, int capacity, int timeout_ms) {
    fd_set fds;
    struct timeval timeout;
    FD_ZERO(&fds); FD_SET(c->sock, &fds);
    timeout.tv_sec = timeout_ms / 1000;
    timeout.tv_usec = (timeout_ms % 1000) * 1000;
    if (select((int)c->sock + 1, &fds, NULL, NULL, &timeout) <= 0) return 0;
    int len = (int)recvfrom(c->sock, (char *)packet, capacity, 0, NULL, NULL);
    CHECK(len > 1 && packet[0] == DV_MARKER);
    memmove(packet, packet + 1, len - 1);
    return len - 1;
}

static void send_to_server(void *user, const uint8_t *data, int len) {
    TestClient *c = (TestClient *)user;
    uint8_t outer[OL_MAX_DATAGRAM + 1];
    CHECK(len <= OL_MAX_DATAGRAM);
    outer[0] = DV_MARKER;
    memcpy(outer + 1, data, len);
    handle_packet(c->server, (const char *)outer, len + 1, &c->addr);
}

static void client_receive(void *user, int lane, uint8_t *data, int len) {
    TestClient *c = (TestClient *)user;
    (void)lane;
    if (len >= 7 && data[0] == DV_STATUS) c->status = data[1];
    if (len == 2 && data[0] == DV_FOLLOW_REPLY) c->follow_result = data[1];
    if (len == DV_AUDIO_SIZE && data[0] == DV_AUDIO) {
        memcpy(c->audio, data, len);
        c->audio_count++;
    }
}

static void receive_transport(TestClient *client) {
    uint8_t packet[OL_MAX_DATAGRAM + 1];
    for (int i = 0; i < 10; i++) {
        int n = read_udp(client, packet, sizeof(packet), 30);
        if (!n) break;
        CHECK(ol_conn_on_datagram(&client->conn, mono_now(), packet, n, client_receive, client));
    }
}

static void send_message(TestClient *client, const uint8_t *data, int len) {
    CHECK(ol_conn_send(&client->conn, OL_LANE_STATE, data, len));
    ol_conn_flush(&client->conn, mono_now(), send_to_server, client);
}

static void connect_voice(Server *s, TestClient *client) {
    memset(client, 0, sizeof(*client));
    client->server = s;
    client->sock = bind_socket(&client->addr);
    uint8_t hello[OL_HS_HELLO_BYTES], packet[OL_MAX_DATAGRAM + 1], auth[OL_HS_AUTH_MAX], ready[OL_HS_RESULT_MAX];
    OlHsClient hs = {0};
    ol_hs_client_hello(hello);
    send_to_server(client, hello, sizeof(hello));
    int len = read_udp(client, packet, sizeof(packet), 1000);
    CHECK(len == OL_HS_CHALLENGE_BYTES);
    len = ol_hs_client_auth(&hs, packet, len, "PUBLIC", "", OL_ROLE_PLAYER, NULL, auth);
    CHECK(len > 0);
    send_to_server(client, auth, len);
    len = read_udp(client, packet, sizeof(packet), 1000);
    CHECK(len > 0 && ol_hs_client_result(&hs, packet, len, ready) == 9 && ready[0] == DV_READY);
    uint64_t id = 0;
    for (int i = 0; i < 8; i++) id |= (uint64_t)ready[1 + i] << (8 * i);
    CHECK(id != 0);
    ol_conn_reset(&client->conn, id);
    ol_conn_set_keys(&client->conn, hs.c2s_key, hs.s2c_key);
}

static void bind_name(TestClient *client, const char *nick) {
    uint8_t msg[34] = {DV_BIND, (uint8_t)strlen(nick)};
    memcpy(msg + 2, nick, msg[1]);
    send_message(client, msg, msg[1] + 2);
    voice_poll(client->server);
    receive_transport(client);
}

static void follow(TestClient *client, const char *nick, int expected) {
    uint8_t msg[34] = {DV_FOLLOW, (uint8_t)strlen(nick)};
    memcpy(msg + 2, nick, msg[1]);
    client->follow_result = 0;
    CHECK(ol_conn_send(&client->conn, OL_LANE_RELIABLE, msg, msg[1] + 2));
    ol_conn_flush(&client->conn, mono_now(), send_to_server, client);
    voice_poll(client->server);
    receive_transport(client);
    CHECK(client->follow_result == expected);
}

static void follow_partner(int who, int voice) {
    platform_init();
    Server *s = calloc(1, sizeof(*s));
    CHECK(s != NULL);
    Addr unused;
    s->sock = bind_socket(&unused);
    s->voice_enabled = voice;
    strcpy(s->panel_id, "0123456789abcdef0123456789abcdef");
    CHECK(ol_hs_server_init(&s->hs, NULL));
    s->n_rooms = 1;
    Room *room = &s->rooms[0];
    room->active = 1;
    room->epoch = 7;
    room->sim_owner = 1000;
    strcpy(room->code, "PUBLIC");
    strcpy(room->world_persist, "male_persistent");
    CHECK(record_shared_checkpoint(room, "Male_Chase"));
    CHECK(record_shared_checkpoint(room, "Male_Torture"));
    Player *target = &s->players[who], *source = &s->players[1 - who];
    target->used = source->used = 1;
    target->id = 1000 + who;
    source->id = 1001 - who;
    strcpy(target->nick, "Requester");
    strcpy(source->nick, "Partner");
    target->in_world = source->in_world = 1;
    target->checkpoint_index = 2;
    source->checkpoint_index = 1;
    source->hero_known = 1;
    source->hero_time = mono_now();
    source->hero_health = 100;
    TestClient client;
    connect_voice(s, &client);
    follow(&client, "Absent", DV_FOLLOW_NO_PLAYER);
    source->in_world = 0;
    follow(&client, "Requester", DV_FOLLOW_NO_WORLD);
    source->in_world = 1;
    source->checkpoint_index = 0;
    follow(&client, "Requester", DV_FOLLOW_NO_CHECKPOINT);
    source->checkpoint_index = 1;
    record_world_report(target, "Male_Torture", "male_persistent");
    follow(&client, "Requester", DV_FOLLOW_SENT);
    CHECK(source->in_world && !target->in_world && room->sim_owner == source->id);
    CHECK(!strcmp(room->world_cp, "Male_Chase") && target->travel_attempts == 1);
    follow(&client, "Requester", DV_FOLLOW_PENDING);
    CHECK(target->travel_attempts == 1);
    record_world_report(target, "Male_Chase", "male_persistent");
    session_join(s, target);
    follow(&client, "Requester", DV_FOLLOW_SAME);
    CHECK(target->in_world && source->in_world);
    ol_conn_free(&client.conn);
    sock_close(client.sock);
    sock_close(s->sock);
    server_free_sessions(s);
    free(s);
    platform_cleanup();
}

static int has_noise(const Player *p, unsigned level, int speaker) {
    const uint8_t *buf = p->conn.state_buf;
    int n = p->conn.state_len;
    for (int i = 0; i + 2 <= n;) {
        int len = dv_read16(buf + i);
        i += 2;
        if (i + len > n) return 0;
        if (len == OL_HEADER_SIZE + DV_NOISE_SIZE && buf[i] == CH_SESS && buf[i + 1] == SESS_VOICE_NOISE) {
            const uint8_t *payload = buf + i + OL_HEADER_SIZE;
            return dv_read16(payload) == 7 && dv_read32(payload + 2) == (uint32_t)speaker &&
                payload[6] == level && dv_read16(payload + 7) == dv_radius(level);
        }
        i += len;
    }
    return 0;
}

static void encrypted_duo_voice(void) {
    platform_init();
    Server *s = calloc(1, sizeof(*s));
    CHECK(s != NULL);
    Addr unused;
    s->sock = bind_socket(&unused);
    s->voice_enabled = 1;
    CHECK(ol_hs_server_init(&s->hs, NULL));
    s->n_rooms = 1;
    s->rooms[0].active = 1;
    s->rooms[0].epoch = 7;
    s->rooms[0].sim_owner = 1000;
    strcpy(s->rooms[0].code, "PUBLIC");
    for (int i = 0; i < 2; i++) {
        Player *p = &s->players[i];
        p->used = p->in_world = p->hero_known = 1;
        p->id = 1000 + i;
        p->hero_health = 100;
        p->hero_time = mono_now();
    }
    strcpy(s->players[0].nick, "Alpha");
    strcpy(s->players[1].nick, "Beta");
    s->players[0].hero_pos[1] = 100.f;
    TestClient a, b;
    connect_voice(s, &a);
    connect_voice(s, &b);
    CHECK(server_room_player_count(s, 0) == 2); // no phantom voice players
    bind_name(&a, "Alpha");
    CHECK(a.status == DV_LINKED);
    bind_name(&b, "Alpha");
    CHECK(b.status == DV_ALREADY_LINKED);
    bind_name(&b, "Beta");
    CHECK(b.status == DV_LINKED);

    uint8_t frame[DV_FRAME_SIZE] = {DV_FRAME, 1, 0, 2};
    for (int i = 4; i < DV_FRAME_SIZE; i++) frame[i] = (uint8_t)i;
    send_message(&a, frame, sizeof(frame));
    CHECK(has_noise(&s->players[0], 2, 1000));
    CHECK(strcmp(duo_voice_status(s, &s->players[0], mono_now()), "falando") == 0);
    CHECK(strcmp(duo_voice_status(s, &s->players[1], mono_now()), "vinculada, sem fala") == 0);
    CHECK(s->players[1].conn.state_len == 0);
    voice_poll(s); receive_transport(&b);
    CHECK(b.audio_count == 1 && b.audio[4] == 255 && (int8_t)b.audio[5] == 127);
    CHECK(memcmp(b.audio + 6, frame + 4, DV_PCM_BYTES) == 0);

    s->players[0].hero_pos[1] = 900.f;
    frame[1]++;
    send_message(&a, frame, sizeof(frame));
    voice_poll(s); receive_transport(&b);
    CHECK(b.audio_count == 1); // 9 m exceeds normal conversation range

    s->players[0].hero_pos[1] = 100.f;
    s->players[0].in_world = 0;
    frame[1]++;
    send_message(&a, frame, sizeof(frame));
    voice_poll(s); receive_transport(&b);
    CHECK(b.audio_count == 1); // map transition is silent

    ol_conn_free(&a.conn); ol_conn_free(&b.conn);
    sock_close(a.sock); sock_close(b.sock); sock_close(s->sock);
    server_free_sessions(s);
    free(s);
    platform_cleanup();
}

int main(void) {
    calibration_and_spatial();
    encrypted_duo_voice();
    follow_partner(0, 0);
    follow_partner(1, 1);
    puts("PASS: player-directed travel with or without voice, either role, and duplicate suppression");
    puts("PASS: microphone levels/gate, spatial attenuation, encrypted two-peer voice, pairing, noise event and map/range isolation");
    return 0;
}

/* Exercise the real session-entry handler without opening a UDP socket. */
#define OPENOL_EMBEDDED
#include "../server.c"

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #condition); \
        exit(EXIT_FAILURE); \
    } \
} while (0)

static Server *fixture(void) {
    Server *s = calloc(1, sizeof(*s));
    CHECK(s != NULL);
    s->n_rooms = 1;
    s->rooms[0].active = 1;
    strcpy(s->rooms[0].code, "TEST");
    CHECK(record_shared_checkpoint(&s->rooms[0], "Male_Chase"));
    strcpy(s->rooms[0].world_persist, "male_persistent");
    s->rooms[0].epoch = 7;

    s->players[0].used = 1;
    s->players[0].id = 1000;
    s->players[0].in_world = 1;
    s->players[0].checkpoint_index = s->rooms[0].checkpoint_count;
    s->rooms[0].sim_owner = s->players[0].id;
    s->players[1].used = 1;
    s->players[1].id = 1001;
    return s;
}

static void destroy_fixture(Server *s) {
    for (int i = 0; i < MAX_CLIENTS; i++)
        ol_conn_free(&s->players[i].conn);
    free(s);
}

static void enter(Server *s, Player *p, uint16_t epoch, uint8_t flags,
                  const char *cp, const char *persist) {
    unsigned char data[OL_HEADER_SIZE + 5 + 2 * MAX_WORLD_NAME] = {0};
    int n = OL_HEADER_SIZE;
    size_t cp_len = strlen(cp), persist_len = strlen(persist);
    CHECK(cp_len < MAX_WORLD_NAME && persist_len < MAX_WORLD_NAME);
    data[0] = CH_SESS;
    data[1] = SESS_ENTER;
    data[n++] = (unsigned char)epoch;
    data[n++] = (unsigned char)(epoch >> 8);
    data[n++] = flags;
    data[n++] = (unsigned char)cp_len;
    memcpy(data + n, cp, cp_len);
    n += (int)cp_len;
    data[n++] = (unsigned char)persist_len;
    memcpy(data + n, persist, persist_len);
    n += (int)persist_len;
    session_enter(s, p, (const char *)data, n);
}

static const OlOutMsg *find_packet(const Player *p, unsigned char type) {
    const OlConn *c = &p->conn;
    for (int i = 0; i < c->out_count; i++) {
        const OlOutMsg *msg = &c->q[(c->out_head + i) % OL_QUEUE_SIZE];
        if (msg->data && msg->len >= OL_HEADER_SIZE &&
            msg->data[0] == CH_SESS && msg->data[1] == type)
            return msg;
    }
    return NULL;
}

static int count_packets(const Player *p, unsigned char type) {
    int count = 0;
    const OlConn *c = &p->conn;
    for (int i = 0; i < c->out_count; i++) {
        const OlOutMsg *msg = &c->q[(c->out_head + i) % OL_QUEUE_SIZE];
        if (msg->data && msg->len >= OL_HEADER_SIZE &&
            msg->data[0] == CH_SESS && msg->data[1] == type)
            count++;
    }
    return count;
}

static void reach_checkpoint(Server *s, Player *p, const char *cp, const char *persist) {
    unsigned char data[OL_HEADER_SIZE + 2 + 2 * MAX_WORLD_NAME] = {0};
    int n = OL_HEADER_SIZE;
    size_t cp_len = strlen(cp), persist_len = strlen(persist);
    CHECK(cp_len < MAX_WORLD_NAME && persist_len < MAX_WORLD_NAME);
    data[0] = CH_SESS;
    data[1] = SESS_CHECKPOINT;
    data[n++] = (unsigned char)cp_len;
    memcpy(data + n, cp, cp_len);
    n += (int)cp_len;
    data[n++] = (unsigned char)persist_len;
    memcpy(data + n, persist, persist_len);
    n += (int)persist_len;
    handle_session(s, p, SESS_CHECKPOINT, (const char *)data, n);
}

static void report_status(Server *s, Player *p, uint16_t epoch,
                          const char *cp, const char *persist) {
    unsigned char data[OL_HEADER_SIZE + 4 + 2 * MAX_WORLD_NAME] = {0};
    int n = OL_HEADER_SIZE;
    size_t cp_len = strlen(cp), persist_len = strlen(persist);
    CHECK(cp_len < MAX_WORLD_NAME && persist_len < MAX_WORLD_NAME);
    data[0] = CH_SESS;
    data[1] = SESS_STATUS;
    data[n++] = (unsigned char)epoch;
    data[n++] = (unsigned char)(epoch >> 8);
    data[n++] = (unsigned char)cp_len;
    memcpy(data + n, cp, cp_len);
    n += (int)cp_len;
    data[n++] = (unsigned char)persist_len;
    memcpy(data + n, persist, persist_len);
    n += (int)persist_len;
    handle_session(s, p, SESS_STATUS, (const char *)data, n);
}

static void expect_world_packet(const Player *p, unsigned char type, const Room *room) {
    const OlOutMsg *msg = find_packet(p, type);
    char cp[MAX_WORLD_NAME], persist[MAX_WORLD_NAME];
    int off = OL_HEADER_SIZE + 2;
    CHECK(msg != NULL && msg->len >= off);
    CHECK((uint16_t)(msg->data[OL_HEADER_SIZE] |
          (msg->data[OL_HEADER_SIZE + 1] << 8)) == room->epoch);
    off = read_world_str((const char *)msg->data, msg->len, off, cp);
    CHECK(off >= 0);
    off = read_world_str((const char *)msg->data, msg->len, off, persist);
    CHECK(off == msg->len);
    CHECK(strcmp(cp, room->world_cp) == 0);
    CHECK(strcmp(persist, room->world_persist) == 0);
}

static void expect_redirect(Server *s) {
    Player *guest = &s->players[1];
    CHECK(s->rooms[0].epoch == 7);
    CHECK(strcmp(s->rooms[0].world_cp, "Male_Chase") == 0);
    CHECK(strcmp(s->rooms[0].world_persist, "male_persistent") == 0);
    CHECK(!guest->in_world);
    CHECK(find_packet(guest, SESS_WORLD) == NULL);
    expect_world_packet(guest, SESS_TRAVEL, &s->rooms[0]);
}

static void rejoin_at_different_checkpoint(void) {
    Server *s = fixture();
    enter(s, &s->players[1], 0, 0, "Male_Start", "male_persistent");
    expect_redirect(s);
    ol_conn_reset(&s->players[1].conn, 1);
    enter(s, &s->players[1], 7, 0, "Male_Chase", "male_persistent");
    CHECK(s->players[1].in_world);
    CHECK(find_packet(&s->players[1], SESS_TRAVEL) == NULL);
    expect_world_packet(&s->players[1], SESS_WORLD, &s->rooms[0]);
    destroy_fixture(s);
}

static void rejoin_at_correct_checkpoint(void) {
    Server *s = fixture();
    enter(s, &s->players[1], 0, 0, "male_chase", "Male_Persistent");
    CHECK(s->players[1].in_world);
    CHECK(find_packet(&s->players[1], SESS_TRAVEL) == NULL);
    expect_world_packet(&s->players[1], SESS_WORLD, &s->rooms[0]);
    destroy_fixture(s);
}

static void rejoin_while_host_is_loading(void) {
    Server *s = fixture();
    s->players[0].in_world = 0;
    enter(s, &s->players[1], 0, 0, "", "DLC_Intro_Persistent");
    expect_redirect(s);
    destroy_fixture(s);
}

static void matching_epoch_wrong_map(void) {
    Server *s = fixture();
    enter(s, &s->players[1], 7, 0, "Sewer_start", "sewer_persistent");
    expect_redirect(s);
    destroy_fixture(s);
}

static void matching_epoch_wrong_checkpoint_while_loading(void) {
    Server *s = fixture();
    enter(s, &s->players[1], 7, 0, "Male_Start", "male_persistent");
    expect_redirect(s);
    destroy_fixture(s);
}

static void stale_reset_cannot_replace_room(void) {
    Server *s = fixture();
    enter(s, &s->players[1], 6, SESS_ENTER_RESET, "Sewer_start", "sewer_persistent");
    expect_redirect(s);
    destroy_fixture(s);
}

static void existing_player_respawns_at_shared_checkpoint(void) {
    Server *s = fixture();
    s->players[1].in_world = 1;
    s->players[1].checkpoint_index = s->rooms[0].checkpoint_count;
    enter(s, &s->players[1], 7, 0, "Male_Start", "male_persistent");
    expect_redirect(s);
    CHECK(s->players[0].in_world && count_packets(&s->players[0], SESS_TRAVEL) == 0);
    enter(s, &s->players[1], 7, 0, "Male_Chase", "male_persistent");
    CHECK(s->players[1].in_world);
    expect_world_packet(&s->players[1], SESS_WORLD, &s->rooms[0]);
    destroy_fixture(s);
}

static void current_world_reset_sends_peers_to_checkpoint(void) {
    Server *s = fixture();
    s->players[1].in_world = 1;
    enter(s, &s->players[0], 7, SESS_ENTER_RESET, "Male_Start", "male_persistent");
    CHECK(s->rooms[0].epoch == 8);
    CHECK(strcmp(s->rooms[0].world_cp, "Male_Start") == 0);
    CHECK(s->players[0].in_world && !s->players[1].in_world);
    expect_world_packet(&s->players[1], SESS_TRAVEL, &s->rooms[0]);
    destroy_fixture(s);
}

static void solo_player_can_start_a_new_world(void) {
    Server *s = fixture();
    s->players[1].used = 0;
    enter(s, &s->players[0], 0, SESS_ENTER_RESET, "Sewer_start", "sewer_persistent");
    CHECK(s->rooms[0].epoch == 8);
    CHECK(strcmp(s->rooms[0].world_persist, "sewer_persistent") == 0);
    CHECK(s->players[0].in_world);
    destroy_fixture(s);
}

static void travel_retries_until_world_acknowledgement(void) {
    Server *s = fixture();
    Player *guest = &s->players[1];
    enter(s, guest, 0, 0, "Male_Start", "male_persistent");
    expect_redirect(s);
    CHECK(guest->travel_attempts == 1);
    CHECK(guest->travel_retry_at > 0.0);

    enter(s, guest, 0, 0, "Male_Start", "male_persistent");
    CHECK(count_packets(guest, SESS_TRAVEL) == 1);
    session_retry_travel(s, guest->travel_retry_at - 0.01);
    CHECK(count_packets(guest, SESS_TRAVEL) == 1);
    session_retry_travel(s, guest->travel_retry_at);
    CHECK(count_packets(guest, SESS_TRAVEL) == 2);
    CHECK(guest->travel_attempts == 2);

    enter(s, guest, 7, 0, "Male_Chase", "male_persistent");
    CHECK(guest->in_world && guest->travel_retry_at == 0.0);
    session_retry_travel(s, mono_now() + 1000.0);
    CHECK(count_packets(guest, SESS_TRAVEL) == 2);
    destroy_fixture(s);
}

static void missing_entry_report_gets_a_travel_request(void) {
    Server *s = fixture();
    Player *guest = &s->players[1];
    session_wait_for_enter(s, guest, 100.0);
    CHECK(count_packets(guest, SESS_TRAVEL) == 0);
    CHECK(guest->travel_retry_at == 100.0 + SESSION_TRAVEL_RETRY_SEC);
    session_retry_travel(s, guest->travel_retry_at);
    expect_redirect(s);
    destroy_fixture(s);
}

static void stalled_client_does_not_reload_forever(void) {
    Server *s = fixture();
    Player *guest = &s->players[1];
    session_request_travel(s, guest, 100.0);
    for (int i = 1; i < SESSION_TRAVEL_MAX_ATTEMPTS; i++)
        session_retry_travel(s, guest->travel_retry_at);
    CHECK(count_packets(guest, SESS_TRAVEL) == SESSION_TRAVEL_MAX_ATTEMPTS);
    session_retry_travel(s, guest->travel_retry_at);
    CHECK(guest->travel_retry_at == 0.0);
    session_request_travel(s, guest, 10000.0);
    CHECK(count_packets(guest, SESS_TRAVEL) == SESSION_TRAVEL_MAX_ATTEMPTS);
    // A genuine world transition starts a new retry budget.
    enter(s, &s->players[0], 7, SESS_ENTER_RESET, "Male_Start", "male_persistent");
    CHECK(guest->travel_epoch == 8 && guest->travel_attempts == 1);
    CHECK(count_packets(guest, SESS_TRAVEL) == SESSION_TRAVEL_MAX_ATTEMPTS + 1);
    destroy_fixture(s);
}

static void normal_progress_does_not_force_a_reload(void) {
    Server *s = fixture();
    Player *guest = &s->players[1];
    guest->in_world = 1;
    report_status(s, guest, 7, "Male_Start", "male_persistent");
    report_status(s, guest, 7, "Male_Start", "male_persistent");
    CHECK(guest->in_world && count_packets(guest, SESS_TRAVEL) == 0);
    destroy_fixture(s);
}

static void silent_desync_gets_redirected(void) {
    Server *s = fixture();
    Player *guest = &s->players[1];
    guest->in_world = 1;
    report_status(s, guest, 7, "Sewer_start", "sewer_persistent");
    CHECK(guest->in_world && count_packets(guest, SESS_TRAVEL) == 0);
    report_status(s, guest, 7, "Male_Start", "male_persistent");
    CHECK(guest->world_mismatches == 0);
    report_status(s, guest, 7, "Sewer_start", "sewer_persistent");
    CHECK(guest->in_world);
    report_status(s, guest, 7, "Sewer_start", "sewer_persistent");
    expect_redirect(s);
    destroy_fixture(s);
}

static void matching_status_can_complete_a_stalled_join(void) {
    Server *s = fixture();
    Player *guest = &s->players[1];
    session_request_travel(s, guest, 100.0);
    report_status(s, guest, 7, "Male_Chase", "male_persistent");
    CHECK(guest->in_world && guest->travel_retry_at == 0.0);
    expect_world_packet(guest, SESS_WORLD, &s->rooms[0]);
    destroy_fixture(s);
}

static void either_partner_can_advance_the_shared_checkpoint(void) {
    Server *s = fixture();
    Room *room = &s->rooms[0];
    Player *host = &s->players[0], *guest = &s->players[1];
    enter(s, guest, 7, 0, "Male_Chase", "male_persistent");
    reach_checkpoint(s, guest, "Male_TortureDone", "male_persistent");
    CHECK(strcmp(room->world_cp, "Male_TortureDone") == 0 && room->checkpoint_count == 2);
    CHECK(guest->checkpoint_index == 2 && host->checkpoint_index == 1);
    CHECK(host->in_world && guest->in_world && room->epoch == 7);
    CHECK(count_packets(host, SESS_TRAVEL) == 0 && count_packets(guest, SESS_TRAVEL) == 0);

    // A lagging partner can report a previously unseen, earlier checkpoint
    // or repeat an older known one, without overwriting the recovery point.
    reach_checkpoint(s, host, "Male_Torture", "male_persistent");
    reach_checkpoint(s, host, "Male_Chase", "male_persistent");
    CHECK(strcmp(room->world_cp, "Male_TortureDone") == 0 && room->checkpoint_count == 2);
    reach_checkpoint(s, host, "male_torturedone", "Male_Persistent");
    CHECK(host->checkpoint_index == 2 && room->checkpoint_count == 2);
    reach_checkpoint(s, host, "Male_Exit", "male_persistent");
    CHECK(strcmp(room->world_cp, "Male_Exit") == 0 && room->checkpoint_count == 3);
    reach_checkpoint(s, guest, "Male_TortureDone", "male_persistent");
    CHECK(strcmp(room->world_cp, "Male_Exit") == 0 && guest->checkpoint_index == 2);
    destroy_fixture(s);
}

static void a_lagging_reset_cannot_rewind_the_other_player(void) {
    Server *s = fixture();
    Player *host = &s->players[0], *guest = &s->players[1];
    enter(s, guest, 7, 0, "Male_Chase", "male_persistent");
    reach_checkpoint(s, host, "Male_TortureDone", "male_persistent");
    enter(s, guest, 7, SESS_ENTER_RESET, "Male_Chase", "male_persistent");
    CHECK(s->rooms[0].epoch == 7 && host->in_world && !guest->in_world);
    CHECK(count_packets(host, SESS_TRAVEL) == 0);
    expect_world_packet(guest, SESS_TRAVEL, &s->rooms[0]);
    destroy_fixture(s);
}

static void previously_reached_checkpoint_cannot_rewind_room(void) {
    Server *s = fixture();
    Player *host = &s->players[0], *guest = &s->players[1];
    enter(s, guest, 7, 0, "Male_Chase", "male_persistent");
    reach_checkpoint(s, host, "Male_TortureDone", "male_persistent");
    reach_checkpoint(s, guest, "Male_TortureDone", "male_persistent");
    enter(s, host, 7, SESS_ENTER_RESET, "Male_Chase", "male_persistent");
    CHECK(s->rooms[0].epoch == 7 && !host->in_world && guest->in_world);
    expect_world_packet(host, SESS_TRAVEL, &s->rooms[0]);
    destroy_fixture(s);
}

static void lagging_player_can_reload_shared_checkpoint_without_restarting_partner(void) {
    Server *s = fixture();
    Player *host = &s->players[0], *guest = &s->players[1];
    enter(s, guest, 7, 0, "Male_Chase", "male_persistent");
    reach_checkpoint(s, host, "Male_Exit", "male_persistent");
    enter(s, guest, 7, SESS_ENTER_RESET, "Male_Exit", "male_persistent");
    CHECK(s->rooms[0].epoch == 7 && host->in_world && guest->in_world);
    CHECK(guest->checkpoint_index == 2 && count_packets(host, SESS_TRAVEL) == 0);
    destroy_fixture(s);
}

static void a_loading_player_cannot_reset_the_world(void) {
    Server *s = fixture();
    Player *guest = &s->players[1];
    enter(s, guest, 7, SESS_ENTER_RESET, "Sewer_start", "sewer_persistent");
    expect_redirect(s);
    enter(s, guest, 7, SESS_ENTER_RESET, "Male_Chase", "male_persistent");
    CHECK(s->rooms[0].epoch == 7 && guest->in_world && s->players[0].in_world);
    CHECK(count_packets(&s->players[0], SESS_TRAVEL) == 0);
    destroy_fixture(s);
}

static void a_new_shared_checkpoint_retargets_inflight_travel(void) {
    Server *s = fixture();
    Player *host = &s->players[0], *guest = &s->players[1];
    session_request_travel(s, guest, 100.0);
    CHECK(guest->travel_checkpoint == 1 && guest->travel_attempts == 1);
    reach_checkpoint(s, host, "Male_Exit", "male_persistent");
    CHECK(s->rooms[0].checkpoint_count == 2 && guest->travel_checkpoint == 1);
    ol_conn_reset(&guest->conn, 1); // old transport travel packet was delivered
    enter(s, guest, 7, 0, "Male_Chase", "male_persistent");
    CHECK(guest->travel_checkpoint == 2 && guest->travel_attempts == 1);
    expect_world_packet(guest, SESS_TRAVEL, &s->rooms[0]);
    enter(s, guest, 7, 0, "Male_Exit", "male_persistent");
    CHECK(guest->in_world && guest->checkpoint_index == 2 && guest->travel_attempts == 0);
    destroy_fixture(s);
}

static void new_shared_checkpoint_restarts_exhausted_travel(void) {
    Server *s = fixture();
    Player *guest = &s->players[1];
    session_request_travel(s, guest, 100.0);
    for (int i = 1; i < SESSION_TRAVEL_MAX_ATTEMPTS; i++)
        session_retry_travel(s, guest->travel_retry_at);
    session_retry_travel(s, guest->travel_retry_at);
    CHECK(guest->travel_retry_at == 0.0);
    ol_conn_reset(&guest->conn, 1);
    reach_checkpoint(s, &s->players[0], "Male_Exit", "male_persistent");
    CHECK(guest->travel_attempts == 1 && guest->travel_checkpoint == 2);
    expect_world_packet(guest, SESS_TRAVEL, &s->rooms[0]);
    destroy_fixture(s);
}

static void explicit_solo_reset_starts_new_checkpoint_history(void) {
    Server *s = fixture();
    Room *room = &s->rooms[0];
    Player *host = &s->players[0];
    s->players[1].used = 0;
    reach_checkpoint(s, host, "Male_Exit", "male_persistent");
    CHECK(room->checkpoint_count == 2);
    enter(s, host, 7, SESS_ENTER_RESET, "Male_Chase", "male_persistent");
    CHECK(room->epoch == 8 && room->checkpoint_count == 1 && host->checkpoint_index == 1);
    reach_checkpoint(s, host, "Male_Exit", "male_persistent");
    CHECK(room->checkpoint_count == 2 && strcmp(room->world_cp, "Male_Exit") == 0);
    destroy_fixture(s);
}

static void empty_checkpoint_and_simulator_cannot_advance_room(void) {
    Server *s = fixture();
    reach_checkpoint(s, &s->players[0], "", "male_persistent");
    s->players[1].is_sim = 1;
    s->players[1].in_world = 1;
    s->players[1].checkpoint_index = 1;
    reach_checkpoint(s, &s->players[1], "Male_Exit", "male_persistent");
    CHECK(s->rooms[0].checkpoint_count == 1 && strcmp(s->rooms[0].world_cp, "Male_Chase") == 0);
    destroy_fixture(s);
}

static void between_maps_the_shared_checkpoint_history_is_replaced(void) {
    Server *s = fixture();
    Room *room = &s->rooms[0];
    Player *host = &s->players[0], *guest = &s->players[1];
    enter(s, guest, 7, 0, "Male_Chase", "male_persistent");
    reach_checkpoint(s, host, "Male_Exit", "male_persistent");
    reach_checkpoint(s, host, "Sewer_Start", "sewer_persistent");
    CHECK(room->epoch == 8 && room->checkpoint_count == 1);
    CHECK(strcmp(room->world_cp, "Sewer_Start") == 0 && host->checkpoint_index == 1);
    CHECK(!guest->in_world && guest->checkpoint_index == 0);
    expect_world_packet(guest, SESS_TRAVEL, room);
    destroy_fixture(s);
}

static void manual_reunion(int leader_index) {
    Server *s = fixture();
    Room *room = &s->rooms[0];
    Player *leader = &s->players[leader_index], *lagging = &s->players[1 - leader_index];
    enter(s, &s->players[1], 7, 0, "Male_Chase", "male_persistent");
    duo_reunite(s, room, leader, lagging, mono_now());
    CHECK(!find_packet(leader, SESS_TRAVEL) && !find_packet(lagging, SESS_TRAVEL));
    reach_checkpoint(s, leader, "Male_Exit", "male_persistent");
    CHECK(strcmp(leader->reported_cp, "Male_Exit") == 0);
    duo_reunite(s, room, leader, lagging, mono_now());
    CHECK(leader->in_world && !lagging->in_world);
    CHECK(room->epoch == 7 && room->sim_owner == leader->id);
    CHECK(!find_packet(leader, SESS_TRAVEL));
    expect_world_packet(lagging, SESS_TRAVEL, room);
    duo_reunite(s, room, leader, lagging, mono_now());
    CHECK(count_packets(lagging, SESS_TRAVEL) == 1);
    enter(s, lagging, 7, 0, "Male_Exit", "male_persistent");
    CHECK(lagging->in_world && lagging->checkpoint_index == room->checkpoint_count);
    destroy_fixture(s);
}

static void panel_reports_rejected_map_and_retries_stalled_travel(void) {
    Server *s = fixture();
    Room *room = &s->rooms[0];
    Player *guest = &s->players[1];
    strcpy(room->code, "PUBLIC");
    strcpy(guest->nick, "Guest\nName");
    enter(s, guest, 7, 0, "Sewer_Start", "sewer_persistent");
    FILE *output = tmpfile();
    CHECK(output != NULL);
    duo_panel(s, output, 0, mono_now());
    rewind(output);
    char text[2048] = {0};
    CHECK(fread(text, 1, sizeof(text) - 1, output) > 0);
    fclose(output);
    CHECK(strstr(text, "Guest?Name") && strstr(text, "sewer_persistent"));
    CHECK(strstr(text, "Male_Chase") && strstr(text, "Sewer_Start"));
    CHECK(count_packets(guest, SESS_TRAVEL) == 1);
    guest->travel_attempts = SESSION_TRAVEL_MAX_ATTEMPTS;
    guest->travel_retry_at = 0;
    duo_reunite(s, room, &s->players[0], guest, mono_now());
    CHECK(guest->travel_attempts == 1 && count_packets(guest, SESS_TRAVEL) == 2);
    destroy_fixture(s);
}

static void load_saved_checkpoint(void) {
    Server *s = fixture();
    Room *room = &s->rooms[0];
    Player *host = &s->players[0], *guest = &s->players[1];
    enter(s, guest, 7, 0, "Male_Chase", "male_persistent");
    CHECK(duo_add_checkpoint(s, "sewer_persistent", "Sewer_Start"));
    CHECK(!duo_add_checkpoint(s, "Sewer_Persistent", "sewer_start"));
    CHECK(!duo_add_checkpoint(s, "sewer_persistent", "bad\nname"));
    CHECK(!duo_add_checkpoint(s, "sewer_persistent", ""));
    duo_load_checkpoint(s, room, 6, 1);
    duo_load_checkpoint(s, room, 7, 2);
    CHECK(room->epoch == 7 && !find_packet(host, SESS_TRAVEL));
    duo_load_checkpoint(s, room, 7, 1);
    CHECK(room->epoch == 8 && room->manual_load && !host->in_world && !guest->in_world);
    CHECK(strcmp(room->world_cp, "Sewer_Start") == 0 && strcmp(room->world_persist, "sewer_persistent") == 0);
    expect_world_packet(host, SESS_TRAVEL, room);
    expect_world_packet(guest, SESS_TRAVEL, room);
    duo_load_checkpoint(s, room, 7, 1);
    CHECK(count_packets(host, SESS_TRAVEL) == 1 && count_packets(guest, SESS_TRAVEL) == 1);
    enter(s, guest, 7, SESS_ENTER_RESET, "Male_Chase", "male_persistent");
    CHECK(!guest->in_world && room->epoch == 8);
    enter(s, guest, 8, 0, "Sewer_Start", "sewer_persistent");
    CHECK(guest->in_world && room->manual_load);
    enter(s, host, 8, 0, "Sewer_Start", "sewer_persistent");
    CHECK(host->in_world && !room->manual_load && room->sim_owner == guest->id);
    duo_load_checkpoint(s, room, 8, 1);
    CHECK(room->epoch == 8 && host->in_world && guest->in_world);
    destroy_fixture(s);
}

static void solo_restore_after_restart(void) {
    Server *s = fixture();
    Room *room = &s->rooms[0];
    Player *host = &s->players[0];
    s->players[1].used = 0;
    CHECK(duo_add_checkpoint(s, "male_persistent", "Male_Start"));
    duo_load_checkpoint(s, room, 7, 1);
    CHECK(room->epoch == 8 && !host->in_world);
    enter(s, host, 7, SESS_ENTER_RESET, "Male_Chase", "male_persistent");
    CHECK(!host->in_world && room->epoch == 8);
    enter(s, host, 8, 0, "Male_Start", "male_persistent");
    CHECK(host->in_world && !room->manual_load);
    destroy_fixture(s);
}

static void intro_is_not_a_recovery_destination(int first) {
    Server *s = fixture();
    Room *room = &s->rooms[0];
    Player *leader = &s->players[first], *partner = &s->players[1 - first];
    room->world_cp[0] = '\0';
    room->checkpoint_count = 0;
    strcpy(room->world_persist, "DLC_Intro_Persistent");
    enter(s, &s->players[1], 0, 0, "", "DLC_Intro_Persistent");
    CHECK(partner->in_world && leader->in_world);
    enter(s, leader, 7, 0, "Male_Chase", "male_persistent");
    CHECK(room->epoch == 8 && strcmp(room->world_cp, "Male_Chase") == 0);
    CHECK(leader->in_world && !partner->in_world);
    CHECK(!find_packet(leader, SESS_TRAVEL));
    expect_world_packet(partner, SESS_TRAVEL, room);
    enter(s, partner, 8, 0, "Male_Chase", "male_persistent");
    CHECK(partner->in_world && leader->in_world);
    destroy_fixture(s);
}

static void empty_room_keeps_duo_destination(int first) {
    Server *s = fixture();
    Room *room = &s->rooms[0];
    Player *leader = &s->players[first], *partner = &s->players[1 - first];
    strcpy(room->code, "PUBLIC");
    enter(s, &s->players[1], 7, 0, "Male_Chase", "male_persistent");
    reach_checkpoint(s, &s->players[0], "Male_ChasePause", "male_persistent");
    strcpy(s->panel_id, "0123456789abcdef0123456789abcdef");
    server_disconnect(s, partner);
    server_disconnect(s, leader);
    CHECK(room->epoch == 8 && room->sim_owner == 0);
    CHECK(strcmp(room->world_cp, "Male_ChasePause") == 0);
    leader->used = 1;
    leader->id = 1002;
    session_wait_for_enter(s, leader, mono_now());
    enter(s, leader, 0, 0, "", "DLC_Intro_Persistent");
    CHECK(!leader->in_world && room->epoch == 8);
    expect_world_packet(leader, SESS_TRAVEL, room);
    enter(s, leader, 8, 0, "Male_ChasePause", "male_persistent");
    CHECK(leader->in_world);
    partner->used = 1;
    partner->id = 1003;
    enter(s, partner, 0, 0, "", "DLC_Intro_Persistent");
    expect_world_packet(partner, SESS_TRAVEL, room);
    enter(s, partner, 8, 0, "Male_ChasePause", "male_persistent");
    CHECK(leader->in_world && partner->in_world);
    CHECK(leader->checkpoint_index == partner->checkpoint_index);
    CHECK(count_packets(leader, SESS_TRAVEL) == 1 && count_packets(partner, SESS_TRAVEL) == 1);
    destroy_fixture(s);
}

static void do_not_send_empty_checkpoint(void) {
    Server *s = fixture();
    Room *room = &s->rooms[0];
    room->world_cp[0] = '\0';
    room->checkpoint_count = 0;
    strcpy(room->world_persist, "DLC_Intro_Persistent");
    Player *guest = &s->players[1];
    session_wait_for_enter(s, guest, 100.0);
    session_retry_travel(s, 130.0);
    CHECK(!find_packet(guest, SESS_TRAVEL));
    enter(s, guest, 0, 0, "", "Intro_Persistent");
    CHECK(!find_packet(guest, SESS_TRAVEL));
    reach_checkpoint(s, &s->players[0], "DLC_Lab_Start", "DLC_Lab_Persistent");
    expect_world_packet(guest, SESS_TRAVEL, room);
    destroy_fixture(s);
}

static void follow_remaining_player_on_rejoin(int who) {
    Server *s = fixture();
    Room *room = &s->rooms[0];
    Player *source = &s->players[who], *returning = &s->players[1 - who];
    strcpy(room->code, "PUBLIC");
    enter(s, &s->players[1], 7, 0, "Male_Chase", "male_persistent");
    reach_checkpoint(s, returning, "Male_Torture", "male_persistent");
    strcpy(s->panel_id, "0123456789abcdef0123456789abcdef");
    server_disconnect(s, returning);
    source->hero_known = 1;
    source->hero_health = 100;
    source->hero_time = mono_now();
    returning->id = 1002;
    returning->used = 1;
    enter(s, returning, 0, 0, "", "DLC_Intro_Persistent");
    CHECK(source->in_world && !returning->in_world && room->epoch == 7);
    CHECK(strcmp(room->world_cp, "Male_Chase") == 0);
    CHECK(count_packets(source, SESS_TRAVEL) == 0);
    expect_world_packet(returning, SESS_TRAVEL, room);
    enter(s, returning, 7, 0, "Male_Chase", "male_persistent");
    CHECK(returning->in_world && source->in_world);
    destroy_fixture(s);
}

int main(void) {
    rejoin_at_different_checkpoint();
    rejoin_at_correct_checkpoint();
    rejoin_while_host_is_loading();
    matching_epoch_wrong_map();
    matching_epoch_wrong_checkpoint_while_loading();
    stale_reset_cannot_replace_room();
    existing_player_respawns_at_shared_checkpoint();
    current_world_reset_sends_peers_to_checkpoint();
    solo_player_can_start_a_new_world();
    travel_retries_until_world_acknowledgement();
    missing_entry_report_gets_a_travel_request();
    stalled_client_does_not_reload_forever();
    normal_progress_does_not_force_a_reload();
    silent_desync_gets_redirected();
    matching_status_can_complete_a_stalled_join();
    either_partner_can_advance_the_shared_checkpoint();
    a_lagging_reset_cannot_rewind_the_other_player();
    previously_reached_checkpoint_cannot_rewind_room();
    lagging_player_can_reload_shared_checkpoint_without_restarting_partner();
    a_loading_player_cannot_reset_the_world();
    a_new_shared_checkpoint_retargets_inflight_travel();
    new_shared_checkpoint_restarts_exhausted_travel();
    explicit_solo_reset_starts_new_checkpoint_history();
    empty_checkpoint_and_simulator_cannot_advance_room();
    between_maps_the_shared_checkpoint_history_is_replaced();
    manual_reunion(0);
    manual_reunion(1);
    panel_reports_rejected_map_and_retries_stalled_travel();
    load_saved_checkpoint();
    solo_restore_after_restart();
    intro_is_not_a_recovery_destination(0);
    intro_is_not_a_recovery_destination(1);
    empty_room_keeps_duo_destination(0);
    empty_room_keeps_duo_destination(1);
    do_not_send_empty_checkpoint();
    follow_remaining_player_on_rejoin(0);
    follow_remaining_player_on_rejoin(1);
    CHECK(ol_lane_for(CH_SESS, SESS_STATUS) == OL_LANE_STATE);
    puts("PASS: 37 session, checkpoint, panel and manual reunion scenarios");
    return EXIT_SUCCESS;
}

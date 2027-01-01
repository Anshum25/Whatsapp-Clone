"use strict";

const assert = require("node:assert/strict");

const {make_user_group} = require("./lib/example_group.cjs");
const {make_realm} = require("./lib/example_realm.cjs");
const {make_stream} = require("./lib/example_stream.cjs");
const {make_bot, make_user} = require("./lib/example_user.cjs");
const {zrequire} = require("./lib/namespace.cjs");
const {run_test} = require("./lib/test.cjs");

const {Filter} = zrequire("filter");
const meetings_data = zrequire("nivasky_meetings_data");
const people = zrequire("people");
const {set_current_user, set_realm} = zrequire("state_data");
const stream_data = zrequire("stream_data");
const timerender = zrequire("timerender");
const user_groups = zrequire("user_groups");
const {initialize_user_settings} = zrequire("user_settings");

timerender.set_display_time_zone("Asia/Kolkata");
initialize_user_settings({
    user_settings: {default_language: "en", twenty_four_hour_time: false},
});

const me = make_user({user_id: 1, full_name: "Me", email: "me@example.com"});
const alice = make_user({user_id: 2, full_name: "Alice", email: "alice@example.com"});
const bob = make_user({user_id: 3, full_name: "Bob", email: "bob@example.com"});
const carol = make_user({user_id: 4, full_name: "Carol", email: "carol@example.com"});
const bot = make_bot({user_id: 5, full_name: "Bot", email: "bot@example.com"});
for (const user of [me, alice, bob, carol, bot]) {
    people.add_active_user(user);
}
people.initialize_current_user(me.user_id);

const everyone = make_user_group({name: "everyone", id: 1, members: new Set([1, 2, 3, 4])});
const nobody = make_user_group({name: "nobody", id: 2, members: new Set()});
user_groups.initialize({realm_user_groups: [everyone, nobody]});
const realm = make_realm({realm_can_create_calls_group: everyone.id});
set_realm(realm);
set_current_user({...me, is_admin: false});

const sales = make_stream({stream_id: 10, name: "Sales", subscribed: true, is_broadcast: false});
stream_data.add_sub_for_tests(sales);

// Wednesday, January 7, 2026, 10:00 AM in India.
const START = Date.UTC(2026, 0, 7, 4, 30) / 1000;
const MINUTE = 60;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;

function make_meeting(opts = {}) {
    const start_time = opts.start_time ?? START;
    const duration_minutes = opts.duration_minutes ?? 30;
    return {
        id: 1,
        organizer_id: alice.user_id,
        stream_id: null,
        title: "Planning",
        description: "",
        is_video: true,
        status: "scheduled",
        start_time,
        duration_minutes,
        repeat: "never",
        timezone: "Asia/Kolkata",
        opens_at: start_time - 10 * MINUTE,
        closes_at: start_time + duration_minutes * MINUTE + HOUR,
        invitees: [{user_id: me.user_id, response: "pending", invited_directly: true}],
        ...opts,
    };
}

function titles(sections) {
    return sections.map((section) => [
        section.title.replace(/^translated: /, ""),
        section.meetings.map((meeting) => meeting.title),
    ]);
}

run_test("store", () => {
    const meeting = make_meeting();
    meetings_data.set_meetings([meeting]);
    assert.equal(meetings_data.get(1), meeting);

    const renamed = make_meeting({title: "New title"});
    meetings_data.update_meeting(renamed);
    assert.equal(meetings_data.get(1), renamed);

    meetings_data.remove_meeting(1);
    assert.equal(meetings_data.get(1), undefined);

    meetings_data.update_meeting(meeting);
    meetings_data.set_meetings([]);
    assert.equal(meetings_data.get(1), undefined);
});

run_test("get_meeting_id_from_url", () => {
    assert.equal(meetings_data.get_meeting_id_from_url("#meetings/12"), 12);
    for (const url of [
        "",
        "#meetings",
        "#meetings/",
        "#meetings/1/2",
        "#meetings/x",
        "/#meetings/1",
    ]) {
        assert.equal(meetings_data.get_meeting_id_from_url(url), undefined);
    }
});

run_test("when people can join", () => {
    const meeting = make_meeting();
    function view(now) {
        return meetings_data.get_view(meeting, now);
    }

    let now = START - 10 * MINUTE - 1;
    assert.equal(view(now).can_join, false);
    assert.equal(view(now).join_hint, "translated: You can join from 9:50 AM.");
    assert.equal(view(now).status_label, undefined);

    now = START - 10 * MINUTE;
    assert.equal(view(now).can_join, true);
    assert.equal(view(now).is_live, true);
    assert.equal(view(now).join_hint, undefined);
    assert.equal(view(now).status_label, "translated: Starting soon");

    assert.equal(view(START).status_label, "translated: Happening now");

    // It is past its planned end, but people may still be talking.
    now = START + 30 * MINUTE;
    assert.equal(view(now).can_join, true);
    assert.equal(view(now).is_live, false);
    assert.equal(view(now).needs_answer, false);
    assert.equal(view(now).status_label, undefined);

    now = START + 90 * MINUTE;
    assert.equal(view(now).can_join, false);
    assert.equal(view(now).can_respond, false);
    assert.equal(view(now).join_hint, undefined);
    assert.equal(view(now).status_label, "translated: Ended");

    const canceled = meetings_data.get_view(make_meeting({status: "canceled"}), START);
    assert.equal(canceled.can_join, false);
    assert.equal(canceled.is_canceled, true);
    assert.equal(canceled.status_label, "translated: Canceled");
    assert.equal(meetings_data.is_over(make_meeting({status: "ended"}), START), true);
});

run_test("answers", () => {
    const meeting = make_meeting();
    let view = meetings_data.get_view(meeting, START - DAY);
    assert.equal(view.can_respond, true);
    assert.equal(view.needs_answer, true);
    assert.equal(view.accepted, false);
    assert.equal(view.going_label, "translated: 1 going");

    meeting.invitees[0].response = "accepted";
    view = meetings_data.get_view(meeting, START - DAY);
    assert.equal(view.accepted, true);
    assert.equal(view.needs_answer, false);
    assert.equal(view.going_label, "translated: 2 going");

    meeting.invitees[0].response = "maybe";
    assert.equal(meetings_data.get_view(meeting, START - DAY).maybe, true);
    meeting.invitees[0].response = "declined";
    assert.equal(meetings_data.get_view(meeting, START - DAY).declined, true);

    // Members of a group are listed only after they answer.
    assert.equal(
        meetings_data.my_response(make_meeting({stream_id: sales.stream_id, invitees: []})),
        "pending",
    );
    view = meetings_data.get_view(make_meeting({organizer_id: me.user_id}), START - DAY);
    assert.equal(view.can_respond, false);
    assert.equal(view.needs_answer, false);

    meetings_data.set_meetings([
        make_meeting({id: 1}),
        make_meeting({id: 2, organizer_id: me.user_id}),
        make_meeting({id: 3, status: "canceled"}),
        make_meeting({id: 4, start_time: START - DAY}),
    ]);
    assert.equal(meetings_data.pending_count(START), 1);
});

run_test("can_change", ({override}) => {
    const {current_user} = zrequire("state_data");
    const theirs = make_meeting();
    const mine = make_meeting({organizer_id: me.user_id});
    assert.equal(meetings_data.can_change(theirs, START), false);
    assert.equal(meetings_data.can_change(mine, START), true);
    assert.equal(meetings_data.can_change({...mine, status: "canceled"}, START), false);
    override(current_user, "is_admin", true);
    assert.equal(meetings_data.can_change(theirs, START), true);
});

run_test("labels", () => {
    function time_label(now) {
        return meetings_data.time_label(make_meeting(), now);
    }
    assert.equal(time_label(START), "translated: translated: Today, 10:00 AM – 10:30 AM");
    assert.equal(
        time_label(START - 11 * HOUR),
        "translated: translated: Tomorrow, 10:00 AM – 10:30 AM",
    );
    assert.equal(time_label(START + DAY), "translated: translated: Yesterday, 10:00 AM – 10:30 AM");
    assert.equal(
        time_label(START - 5 * DAY),
        "translated: Wednesday, January 7, 2026, 10:00 AM – 10:30 AM",
    );

    assert.deepEqual(
        meetings_data.REPEAT_OPTIONS.map((repeat) => meetings_data.repeat_label(repeat)),
        [
            "translated: Does not repeat",
            "translated: Every day",
            "translated: Monday to Friday",
            "translated: Every week",
            "translated: Every month",
        ],
    );
    assert.equal(
        meetings_data.get_view(make_meeting({repeat: "daily"}), START).repeat_label,
        "translated: Every day",
    );

    assert.equal(meetings_data.duration_label(30), "translated: 30 minutes");
    assert.equal(meetings_data.duration_label(60), "translated: 1 hour");
    assert.equal(meetings_data.duration_label(90), "translated: 1 h 30 min");
});

run_test("invited people", () => {
    function invited_label(opts) {
        return meetings_data.get_view(make_meeting(opts), START).invited_label;
    }
    assert.equal(invited_label(), "Alice");
    assert.equal(invited_label({stream_id: sales.stream_id}), "Sales, Alice");
    // A group that the user was never told about.
    assert.equal(invited_label({stream_id: 999}), "translated: Private group, Alice");
    const invitees = [
        {user_id: bob.user_id, response: "declined", invited_directly: true},
        {user_id: carol.user_id, response: "accepted", invited_directly: true},
        {user_id: 999, response: "pending", invited_directly: true},
        {user_id: me.user_id, response: "maybe", invited_directly: false},
    ];
    assert.equal(
        invited_label({organizer_id: me.user_id, invitees}),
        "translated: Bob, Carol and 1 other",
    );

    const attendees = meetings_data.get_attendees(make_meeting({invitees}));
    assert.deepEqual(
        attendees.map(({name, response_label}) => [name, response_label]),
        [
            ["Alice", "translated: Organizer"],
            ["Carol", "translated: Going"],
            ["translated: You", "translated: Maybe"],
            ["translated: Unknown user", "translated: No answer yet"],
            ["Bob", "translated: Not going"],
        ],
    );
    assert.equal(attendees[3].avatar_url, undefined);
    assert.notEqual(attendees[1].avatar_url, undefined);
});

run_test("get_sections", () => {
    meetings_data.set_meetings([
        make_meeting({id: 1, title: "Next week", start_time: START + 7 * DAY}),
        make_meeting({id: 2, title: "Tomorrow", start_time: START + DAY}),
        make_meeting({id: 3, title: "Tonight", start_time: START + 8 * HOUR}),
        make_meeting({id: 4, title: "Running"}),
        make_meeting({id: 5, title: "Last week", start_time: START - 7 * DAY}),
        make_meeting({id: 6, title: "This morning", start_time: START - HOUR}),
        make_meeting({id: 7, title: "Called off", status: "canceled", stream_id: 10}),
    ]);
    assert.deepEqual(titles(meetings_data.get_sections("", START)), [
        ["Now", ["Running"]],
        ["Today", ["Tonight"]],
        ["Upcoming", ["Tomorrow", "Next week"]],
        ["Past", ["Called off", "This morning", "Last week"]],
    ]);
    assert.deepEqual(titles(meetings_data.get_sections(" TON", START)), [["Today", ["Tonight"]]]);
    assert.deepEqual(titles(meetings_data.get_sections("sales", START)), [
        ["Past", ["Called off"]],
    ]);
    assert.equal(meetings_data.get_sections("alice", START).length, 4);
    assert.deepEqual(meetings_data.get_sections("nothing", START), []);
});

run_test("get_chat_invitees", ({override}) => {
    function get_invitees(operator, operand) {
        return meetings_data.get_chat_invitees(new Filter([{operator, operand}]));
    }
    assert.equal(meetings_data.get_chat_invitees(undefined), undefined);
    assert.deepEqual(get_invitees("channel", "10"), {stream_id: 10, user_ids: []});
    assert.equal(get_invitees("channel", "999"), undefined);
    override(sales, "is_broadcast", true);
    assert.equal(get_invitees("channel", "10"), undefined);

    assert.deepEqual(get_invitees("dm", [2, 3]), {stream_id: undefined, user_ids: [2, 3]});
    assert.equal(get_invitees("dm", [me.user_id]), undefined);
    assert.equal(get_invitees("dm", [bot.user_id]), undefined);
    assert.equal(get_invitees("is", "starred"), undefined);

    override(realm, "realm_can_create_calls_group", nobody.id);
    assert.equal(get_invitees("dm", [2]), undefined);
});

function get_calendar_lines(opts) {
    const file = meetings_data.get_calendar_file(
        make_meeting(opts),
        "https://chat.example.com/#meetings/1",
        START - DAY,
    );
    assert.ok(file.endsWith("END:VCALENDAR\r\n"));
    for (const line of file.split("\r\n")) {
        assert.ok(new TextEncoder().encode(line).length <= 75);
    }
    return file.replaceAll("\r\n ", "").split("\r\n");
}

run_test("get_calendar_file", () => {
    let lines = get_calendar_lines({
        title: "Plan; A, B\\C",
        description: `First line\nSecond line ${"é😀".repeat(40)}`,
    });
    for (const line of [
        "UID:nivasky-meeting-1@chat.example.com",
        "DTSTAMP:20260106T043000Z",
        "DTSTART:20260107T043000Z",
        "DTEND:20260107T050000Z",
        String.raw`SUMMARY:Plan\; A\, B\\C`,
        String.raw`DESCRIPTION:First line\nSecond line ${"é😀".repeat(40)}\n\nhttps://chat.example.com/#meetings/1`,
    ]) {
        assert.ok(lines.includes(line), line);
    }
    assert.ok(lines.every((line) => !line.startsWith("RRULE")));

    lines = get_calendar_lines({repeat: "weekly"});
    assert.ok(lines.includes("DTSTART;TZID=Asia/Kolkata:20260107T100000"));
    assert.ok(lines.includes("DTEND;TZID=Asia/Kolkata:20260107T103000"));
    assert.ok(lines.includes("DESCRIPTION:https://chat.example.com/#meetings/1"));

    // At this time it is already January 31 in India, but not yet in UTC.
    const late = Date.UTC(2026, 0, 30, 19, 0) / 1000;
    for (const [opts, rule] of [
        [{repeat: "daily"}, "FREQ=DAILY"],
        [{repeat: "weekdays"}, "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"],
        [{repeat: "weekly"}, "FREQ=WEEKLY;BYDAY=WE"],
        [{repeat: "weekly", start_time: late}, "FREQ=WEEKLY;BYDAY=SA"],
        [{repeat: "monthly"}, "FREQ=MONTHLY;BYMONTHDAY=7"],
        [{repeat: "monthly", start_time: late}, "FREQ=MONTHLY;BYMONTHDAY=28,29,30,31;BYSETPOS=-1"],
    ]) {
        assert.ok(get_calendar_lines(opts).includes(`RRULE:${rule}`), rule);
    }
});

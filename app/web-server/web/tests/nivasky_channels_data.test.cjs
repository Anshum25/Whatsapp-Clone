"use strict";

const assert = require("node:assert/strict");

const {make_user_group} = require("./lib/example_group.cjs");
const {make_realm} = require("./lib/example_realm.cjs");
const {make_stream} = require("./lib/example_stream.cjs");
const {make_user} = require("./lib/example_user.cjs");
const {zrequire} = require("./lib/namespace.cjs");
const {run_test} = require("./lib/test.cjs");

const channels_data = zrequire("nivasky_channels_data");
const peer_data = zrequire("peer_data");
const people = zrequire("people");
const {set_current_user, set_realm} = zrequire("state_data");
const stream_data = zrequire("stream_data");
const user_groups = zrequire("user_groups");
const {initialize_user_settings} = zrequire("user_settings");

const me = make_user({user_id: 1, full_name: "Me", email: "me@example.com"});
people.add_active_user(me);
people.initialize_current_user(me.user_id);
set_current_user(me);
set_realm(make_realm());

const user_settings = {
    default_language: "en",
    enable_stream_desktop_notifications: false,
    enable_stream_push_notifications: false,
};
initialize_user_settings({user_settings});

const nobody = make_user_group({
    name: "role:nobody",
    id: 1,
    members: new Set(),
    is_system_group: true,
    direct_subgroup_ids: new Set(),
});
user_groups.initialize({realm_user_groups: [nobody]});

function add_channel(opts, follower_count) {
    const sub = make_stream({
        is_broadcast: true,
        can_add_subscribers_group: nobody.id,
        can_administer_channel_group: nobody.id,
        can_subscribe_group: nobody.id,
        ...opts,
    });
    stream_data.add_sub_for_tests(sub);
    peer_data.set_subscribers(
        sub.stream_id,
        Array.from({length: follower_count}, (_, i) => i + 100),
    );
    return sub;
}

function test(label, f) {
    run_test(label, (helpers) => {
        stream_data.clear_subscriptions();
        f(helpers);
    });
}

test("avatar", () => {
    assert.equal(channels_data.avatar_initial("news"), "N");
    assert.equal(channels_data.avatar_initial("🎉 party"), "🎉");
    assert.equal(channels_data.avatar_tint("news"), channels_data.avatar_tint("notes"));
});

test("follower_label", () => {
    const channel = add_channel({stream_id: 1, name: "news"}, 1);
    assert.equal(channels_data.follower_label(channel.stream_id), "translated: 1 follower");
    const popular = add_channel({stream_id: 2, name: "popular"}, 1500);
    assert.equal(channels_data.follower_label(popular.stream_id), "translated: 1.5K followers");
});

test("followed channels leave out groups and archived channels", () => {
    const news = add_channel({stream_id: 1, name: "news"}, 1);
    add_channel({stream_id: 2, name: "a group", is_broadcast: false}, 1);
    add_channel({stream_id: 3, name: "old news", is_archived: true}, 1);
    add_channel({stream_id: 4, name: "not followed", subscribed: false}, 1);

    assert.deepEqual(
        channels_data.followed_channels().map((sub) => sub.stream_id),
        [news.stream_id],
    );
});

test("channels to discover are sorted by followers, then name", () => {
    add_channel({stream_id: 1, name: "small", subscribed: false}, 1);
    add_channel({stream_id: 2, name: "zebra", subscribed: false}, 5);
    add_channel({stream_id: 3, name: "apple", subscribed: false}, 5);
    add_channel({stream_id: 4, name: "followed"}, 9);
    add_channel({stream_id: 5, name: "group", subscribed: false, is_broadcast: false}, 9);
    add_channel({stream_id: 6, name: "archived", subscribed: false, is_archived: true}, 9);

    assert.deepEqual(
        channels_data.channels_to_discover().map((sub) => sub.name),
        ["apple", "zebra", "small"],
    );
});

test("get_header", () => {
    const channel = add_channel({stream_id: 1, name: "news", push_notifications: true}, 1);
    const header = channels_data.get_header(channel);
    assert.equal(header.stream_id, 1);
    assert.equal(header.name, "news");
    assert.equal(header.initial, "N");
    assert.equal(header.following, true);
    assert.equal(header.can_follow, true);
    assert.equal(header.notifications_on, true);

    const archived = add_channel({stream_id: 2, name: "old", is_archived: true}, 1);
    assert.equal(channels_data.get_header(archived).can_follow, false);
    assert.equal(channels_data.get_header(archived).notifications_on, false);

    const desktop = add_channel({stream_id: 3, name: "loud", desktop_notifications: true}, 1);
    assert.equal(channels_data.notifications_on(desktop.stream_id), true);
});

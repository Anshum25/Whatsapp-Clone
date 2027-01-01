import renderChats from "../templates/nivasky.hbs";

import * as hash from "./hash_util.ts";
import {$t} from "./i18n.ts";
import * as messages from "./message_store.ts";
import * as muted from "./muted_users.ts";
import * as narrow_state from "./narrow_state.ts";
import * as nivasky_channels from "./nivasky_channels.ts";
import * as channels_data from "./nivasky_channels_data.ts";
import * as nivasky_info from "./nivasky_info.ts";
import * as nivasky_meetings from "./nivasky_meetings.ts";
import * as meetings_data from "./nivasky_meetings_data.ts";
import * as nivasky_users from "./nivasky_users.ts";
import * as people from "./people.ts";
import * as dms from "./pm_conversations.ts";
import * as settings_data from "./settings_data.ts";
import * as sidebar from "./sidebar_ui.ts";
import {current_user} from "./state_data.ts";
import * as streams from "./stream_data.ts";
import * as history from "./stream_topic_history.ts";
import * as timerender from "./timerender.ts";
import * as unread from "./unread.ts";

// Channels to suggest before "Discover more" is chosen.
const SUGGESTED_CHANNELS = 5;

const HOME_HASHES = new Set(["", "#", "#inbox", "#recent"]);

const QUOTE_LINK =
    "p:first-child:has(+ blockquote) > .user-mention.silent:first-child + a[href*='#narrow/']";

function element(tag, cls, text = "") {
    const node = document.createElement(tag);
    node.className = cls;
    node.textContent = text;
    return node;
}

function chat_rows() {
    const rows = [];
    for (const {user_ids_string: ids, max_message_id: id} of dms.recent.get()) {
        const group = ids.includes(",");
        if (!group && Number(ids) === people.WELCOME_BOT?.user_id) {
            continue;
        }
        rows.push({
            id,
            group,
            name: people.format_recipients(ids, "narrow"),
            url: hash.pm_with_url(ids),
            count: unread.num_unread_for_user_ids_string(ids),
            avatar: group ? null : people.small_avatar_url_for_user_id(Number(ids)),
        });
    }
    for (const sub of streams.subscribed_subs()) {
        if (sub.is_archived || sub.is_broadcast) {
            continue;
        }
        const key = sub.stream_id;
        rows.push({
            id: history.get_max_message_id(key),
            name: sub.name,
            group: true,
            url: hash.by_stream_url(key),
            count: unread.unread_count_info_for_stream(key).unmuted_count,
        });
    }
    return sort_by_latest(rows);
}

function sort_by_latest(rows) {
    return rows.toSorted((a, b) => b.id - a.id || a.name.localeCompare(b.name));
}

function channel_row(sub) {
    const key = sub.stream_id;
    return {
        id: history.get_max_message_id(key),
        name: sub.name,
        channel_id: key,
        detail: channels_data.follower_label(key),
        url: hash.by_stream_url(key),
        count: sub.subscribed ? unread.unread_count_info_for_stream(key).unmuted_count : 0,
    };
}

function contact_rows() {
    return people
        .get_realm_active_human_users()
        .map((user) => ({
            name: people.is_my_user_id(user.user_id)
                ? $t({defaultMessage: "{name} (you)"}, {name: user.full_name})
                : user.full_name,
            detail: people.is_my_user_id(user.user_id)
                ? $t({defaultMessage: "Message yourself"})
                : (user.delivery_email ?? ""),
            group: false,
            url: hash.pm_with_url(String(user.user_id)),
            count: 0,
            avatar: people.small_avatar_url_for_user_id(user.user_id),
        }))
        .toSorted((a, b) => a.name.localeCompare(b.name));
}

function current_chat_url() {
    return window.location.hash.split("/").slice(0, 3).join("/");
}

function message_summary(content) {
    const template = document.createElement("template");
    template.innerHTML = content;
    const body = template.content;
    // An answer shows its own text, not the quote above it.
    if (body.querySelector(QUOTE_LINK)) {
        body.querySelector("p").remove();
        body.querySelector("blockquote").remove();
    }
    const first = body.querySelector("p");
    if (first?.textContent.trim() === "\u21AA Forwarded") {
        first.remove();
    }
    const file = body.querySelector('a[href*="/user_uploads/"]');
    const has_image = body.querySelector("img:not(.emoji)") !== null;
    for (const emoji of body.querySelectorAll(".emoji")) {
        const code = /emoji-([\da-f-]+)/.exec(emoji.className)?.[1];
        if (code) {
            emoji.textContent = String.fromCodePoint(
                ...code.split("-").map((part) => Number.parseInt(part, 16)),
            );
        }
    }
    for (const node of body.querySelectorAll(".message_inline_image, .message_embed")) {
        node.remove();
    }
    if (has_image) {
        for (const link of body.querySelectorAll('a[href*="/user_uploads/"]')) {
            link.remove();
        }
    }
    for (const node of body.querySelectorAll("time")) {
        const time = new Date(node.dateTime);
        if (!Number.isNaN(time.getTime())) {
            node.textContent = timerender.format_markdown_time(time);
        }
    }
    const text = body.textContent.trim().replaceAll(/\s+/g, " ").slice(0, 100);
    if (has_image) {
        return "📷 " + (text || $t({defaultMessage: "Photo"}));
    }
    if (file) {
        return "📎 " + (text || $t({defaultMessage: "File"}));
    }
    return text || $t({defaultMessage: "Message"});
}

function format_time(timestamp) {
    const date = new Date(timestamp * 1000);
    return date.toDateString() === new Date().toDateString()
        ? date.toLocaleTimeString([], {hour: "2-digit", minute: "2-digit"})
        : date.toLocaleDateString([], {day: "numeric", month: "short"});
}

function make_row(row) {
    const link = element("a", "nv-row");
    link.href = row.url;
    if (current_chat_url() === row.url) {
        link.setAttribute("aria-current", "page");
    }
    const avatar = element("span", "nv-avatar", row.name.slice(0, 1).toUpperCase());
    avatar.dataset.tint = String(row.name.codePointAt(0) % 5);
    if (row.avatar) {
        const img = element("img", "nv-photo");
        img.alt = "";
        img.src = row.avatar;
        img.addEventListener("error", () => {
            img.remove();
        });
        avatar.append(img);
    } else if (row.channel_id === undefined) {
        avatar.replaceChildren(element("i", "zulip-icon zulip-icon-users"));
    }

    const top = element("span", "nv-line");
    top.append(element("span", "nv-name", row.name));
    const message = messages.get(row.id);
    let preview =
        row.detail ??
        (row.group
            ? $t({defaultMessage: "Group conversation"})
            : $t({defaultMessage: "Direct message"}));
    if (message && !muted.is_user_muted(message.sender_id)) {
        top.append(element("time", "nv-time", format_time(message.timestamp)));
        let sender = "";
        if (row.channel_id !== undefined) {
            sender = "";
        } else if (people.is_my_user_id(message.sender_id)) {
            sender = $t({defaultMessage: "You:"}) + " ";
        } else if (row.group) {
            sender = message.sender_full_name + ": ";
        }
        preview = sender + message_summary(message.content);
    }
    const bottom = element("span", "nv-line");
    bottom.append(element("span", "nv-preview", preview));
    if (row.count > 0) {
        bottom.append(element("span", "nv-count", String(row.count)));
    }
    const body = element("span", "nv-body");
    body.append(top, bottom);
    link.append(avatar, body);
    return link;
}

function make_suggestion(row) {
    const wrapper = element("div", "nv-suggestion");
    const button = element("button", "nv-follow", $t({defaultMessage: "Follow"}));
    button.type = "button";
    button.dataset.streamId = String(row.channel_id);
    button.setAttribute("aria-label", $t({defaultMessage: "Follow {name}"}, {name: row.name}));
    // Before following, the size of the channel is more useful than its last post.
    wrapper.append(make_row({...row, id: undefined}), button);
    return wrapper;
}

function update_channel_view() {
    const sub = narrow_state.stream_sub();
    const channel = sub?.is_broadcast ? sub : undefined;
    const can_post =
        channel !== undefined &&
        !channel.is_archived &&
        streams.can_post_messages_in_stream(channel);
    document.body.classList.toggle("nv-channel", channel !== undefined);
    document.body.classList.toggle("nv-channel-read-only", channel !== undefined && !can_post);
    const bar = document.querySelector("#nv-channel-bar");
    const can_follow =
        channel !== undefined &&
        !channel.subscribed &&
        channels_data.get_header(channel).can_follow;
    const key =
        channel && !can_post ? `${channel.stream_id}:${can_follow}:${channel.is_archived}` : "";
    if (!bar || (bar.dataset.key ?? "") === key) {
        return;
    }
    bar.dataset.key = key;
    if (key === "") {
        bar.replaceChildren();
    } else if (can_follow) {
        const button = element("button", "nv-follow", $t({defaultMessage: "Follow"}));
        button.type = "button";
        button.dataset.streamId = String(channel.stream_id);
        bar.replaceChildren(
            element("span", "", $t({defaultMessage: "Follow this channel to get its updates."})),
            button,
        );
    } else {
        const text = channel.is_archived
            ? $t({defaultMessage: "This channel was deleted."})
            : $t({defaultMessage: "Only channel admins can post."});
        bar.replaceChildren(element("span", "", text));
    }
}

function matches_filter(row, filter) {
    switch (filter) {
        case "unread":
            return row.count > 0;
        case "direct":
            return !row.group;
        case "groups":
            return row.group;
        default:
            return true;
    }
}

export function initialize() {
    const rail = document.querySelector("#left-sidebar");
    if (!rail || rail.querySelector(".nv-panel")) {
        return;
    }
    document.body.classList.add("nv-app", "hide-right-sidebar");
    document.body.classList.toggle("nv-member", !current_user.is_admin);
    sidebar.update_sidebar_aria_expanded();
    const panel = element("div", "nv-panel");
    const can_create_channels = settings_data.user_can_create_public_streams();
    panel.innerHTML = renderChats({
        is_admin: current_user.is_admin,
        can_create_channels,
        can_create_meetings: settings_data.user_can_create_call_links(),
    });
    nivasky_users.initialize();
    nivasky_channels.initialize();
    nivasky_info.initialize();
    nivasky_meetings.initialize();
    rail.prepend(panel);

    const list = panel.querySelector(":scope .nv-rows");
    const search = panel.querySelector("input");
    const title = panel.querySelector(".nv-title");
    const filters = [...panel.querySelectorAll(".nv-filters button")];
    let filter = "all";
    const rail_buttons = [...panel.querySelectorAll(".nv-rail-button")];
    let page = "chats";
    let choosing_contact = false;
    let show_all_suggestions = false;
    let signature;

    function set_rail_count(target, count, label, label_with_count) {
        const button = rail_buttons.find((item) => item.dataset.page === target);
        button.querySelector(":scope .nv-rail-count").textContent =
            count === 0 ? "" : count > 99 ? "99+" : String(count);
        button.setAttribute("aria-label", count === 0 ? label : label_with_count);
    }

    function set_unread_count(target, rows, label) {
        const count = rows.reduce((total, row) => total + row.count, 0);
        set_rail_count(
            target,
            count,
            label,
            $t({defaultMessage: "{label}, {count} unread"}, {label, count}),
        );
    }

    function render_meetings(query) {
        const html = nivasky_meetings.render_list(query);
        if (html === signature) {
            return;
        }
        signature = html;
        const focused = list.contains(document.activeElement) ? document.activeElement : undefined;
        list.innerHTML = html;
        if (focused?.dataset.meetingId !== undefined) {
            [...list.querySelectorAll(":scope .nv-meeting-open, :scope .nv-meeting-join")]
                .find(
                    (button) =>
                        button.className === focused.className &&
                        button.dataset.meetingId === focused.dataset.meetingId,
                )
                ?.focus();
        }
    }

    function render_channels(followed, query) {
        const matches = (row) => row.name.toLowerCase().includes(query);
        const suggestions = channels_data
            .channels_to_discover()
            .map((sub) => channel_row(sub))
            .filter((row) => matches(row));
        const rows = followed.filter((row) => matches(row));
        const visible_suggestions =
            show_all_suggestions || query !== ""
                ? suggestions
                : suggestions.slice(0, SUGGESTED_CHANNELS);
        const key = JSON.stringify([
            window.location.hash,
            rows.map((row) => [row, messages.get(row.id)?.content]),
            visible_suggestions,
            suggestions.length,
        ]);
        if (key === signature) {
            return;
        }
        signature = key;
        const nodes = rows.map((row) => make_row(row));
        if (visible_suggestions.length > 0) {
            nodes.push(
                element("h2", "nv-section", $t({defaultMessage: "Find channels to follow"})),
                ...visible_suggestions.map((row) => make_suggestion(row)),
            );
        }
        if (visible_suggestions.length < suggestions.length) {
            const button = element(
                "button",
                "nv-wide-button nv-discover-more",
                $t({defaultMessage: "Discover more"}),
            );
            button.type = "button";
            nodes.push(button);
        }
        if (nodes.length === 0) {
            nodes.push(
                element(
                    "div",
                    "nv-empty",
                    query === ""
                        ? $t({defaultMessage: "No channels yet"})
                        : $t({defaultMessage: "Nothing found"}),
                ),
            );
        }
        if (can_create_channels && query === "") {
            const button = element(
                "button",
                "nv-wide-button nv-channel-create",
                $t({defaultMessage: "Create channel"}),
            );
            button.type = "button";
            nodes.push(button);
        }
        list.replaceChildren(...nodes);
    }

    function refresh() {
        const url = current_chat_url();
        const chats = chat_rows();
        document.body.classList.toggle("nv-home", HOME_HASHES.has(window.location.hash));
        document.body.classList.toggle(
            "nv-direct",
            url.startsWith("#narrow/dm/") && !url.split("/", 3)[2].split("-", 1)[0].includes(","),
        );

        update_channel_view();
        const followed = sort_by_latest(
            channels_data.followed_channels().map((sub) => channel_row(sub)),
        );
        set_unread_count("chats", chats, $t({defaultMessage: "Chats"}));
        set_unread_count("channels", followed, $t({defaultMessage: "Channels"}));
        const invitation_count = meetings_data.pending_count(meetings_data.current_time());
        set_rail_count(
            "meetings",
            invitation_count,
            $t({defaultMessage: "Meetings"}),
            $t(
                {
                    defaultMessage:
                        "Meetings, {invitation_count, plural, one {# new invitation} other {# new invitations}}",
                },
                {invitation_count},
            ),
        );

        const query = search.value.trim().toLowerCase();
        if (page === "meetings") {
            render_meetings(query);
            return;
        }
        if (page === "channels") {
            render_channels(followed, query);
            return;
        }
        const rows = (choosing_contact ? contact_rows() : chats).filter(
            (row) =>
                row.name.toLowerCase().includes(query) &&
                (choosing_contact || matches_filter(row, filter)),
        );
        const key = JSON.stringify([
            window.location.hash,
            choosing_contact,
            rows.map((row) => [row, messages.get(row.id)?.content]),
        ]);
        if (key === signature) {
            return;
        }
        signature = key;
        list.replaceChildren(...rows.map((row) => make_row(row)));
        if (rows.length === 0) {
            const text =
                filter === "unread" && !choosing_contact
                    ? $t({defaultMessage: "No unread chats"})
                    : $t({defaultMessage: "Nothing found"});
            list.append(element("div", "nv-empty", text));
        }
    }

    function show_contacts(show) {
        choosing_contact = show;
        panel.classList.toggle("nv-choosing", show);
        if (show) {
            title.textContent = $t({defaultMessage: "New chat"});
            search.placeholder = $t({defaultMessage: "Search people"});
        } else if (page === "channels") {
            title.textContent = $t({defaultMessage: "Channels"});
            search.placeholder = $t({defaultMessage: "Search channels"});
        } else if (page === "meetings") {
            title.textContent = $t({defaultMessage: "Meetings"});
            search.placeholder = $t({defaultMessage: "Search meetings"});
        } else {
            title.textContent = $t({defaultMessage: "Chats"});
            search.placeholder = $t({defaultMessage: "Search chats and groups"});
        }
        search.value = "";
        refresh();
        list.scrollTop = 0;
        if (show) {
            search.focus();
        }
    }

    function show_page(new_page) {
        page = new_page;
        show_all_suggestions = false;
        panel.classList.toggle("nv-channels-page", page === "channels");
        panel.classList.toggle("nv-meetings-page", page === "meetings");
        for (const button of rail_buttons) {
            button.setAttribute("aria-pressed", String(button.dataset.page === page));
        }
        show_contacts(false);
    }

    // Following a link to a chat or channel shows the page that lists it.
    function show_page_for_current_chat() {
        const hash_parts = window.location.hash.split("/", 3);
        if (hash_parts[0] !== "#narrow" || !["channel", "dm"].includes(hash_parts[1])) {
            return;
        }
        const new_page = narrow_state.stream_sub()?.is_broadcast ? "channels" : "chats";
        if (new_page !== page) {
            show_page(new_page);
        }
    }

    document.querySelector(".nv-phone-back")?.addEventListener("click", () => {
        window.location.hash = "#inbox";
    });
    for (const button of rail_buttons) {
        button.addEventListener("click", () => {
            show_page(button.dataset.page);
        });
    }
    list.addEventListener("click", (event) => {
        if (event.target.closest(".nv-discover-more")) {
            show_all_suggestions = true;
            refresh();
        }
    });
    panel.querySelector(".nv-contacts-open").addEventListener("click", () => {
        show_contacts(true);
    });
    panel.querySelector(".nv-contacts-close").addEventListener("click", () => {
        show_contacts(false);
    });
    for (const button of filters) {
        button.addEventListener("click", () => {
            filter = button.dataset.filter;
            for (const item of filters) {
                item.setAttribute("aria-pressed", String(item === button));
            }
            refresh();
        });
    }
    panel.addEventListener("click", (event) => {
        if (!event.target.closest("a.nv-row")) {
            return;
        }
        if (choosing_contact) {
            show_contacts(false);
        }
        if (sidebar.left_sidebar_expanded_as_overlay) {
            sidebar.hide_streamlist_sidebar();
        }
    });
    // The whole quote opens the original message.
    document.body.addEventListener(
        "click",
        (event) => {
            const quote = event.target.closest(".message_content > blockquote");
            const heading = quote?.previousElementSibling;
            const link = heading?.parentElement.querySelector(QUOTE_LINK);
            if (link && link.parentElement === heading && !event.target.closest("a")) {
                event.preventDefault();
                event.stopPropagation();
                link.click();
            }
        },
        {capture: true},
    );
    search.addEventListener("input", refresh);
    search.addEventListener("keydown", (event) => {
        event.stopPropagation();
        if (event.key === "Escape") {
            show_contacts(false);
            search.blur();
        }
    });
    window.addEventListener("hashchange", () => {
        show_page_for_current_chat();
        refresh();
    });

    let queued = false;
    function queue_refresh() {
        if (queued) {
            return;
        }
        queued = true;
        requestAnimationFrame(() => {
            queued = false;
            refresh();
        });
    }
    window.addEventListener("nv-messages", queue_refresh);
    window.addEventListener("nv-channels", queue_refresh);
    window.addEventListener("nv-meetings", queue_refresh);
    const observer = new MutationObserver(queue_refresh);
    for (const node of document.querySelectorAll(
        "#left_sidebar_scroll_container, #message-lists-container",
    )) {
        observer.observe(node, {childList: true, subtree: true, characterData: true});
    }
    show_page_for_current_chat();
    refresh();
}

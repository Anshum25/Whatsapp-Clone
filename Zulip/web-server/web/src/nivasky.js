import renderChats from "../templates/nivasky.hbs";

import * as hash from "./hash_util.ts";
import {$t} from "./i18n.ts";
import * as messages from "./message_store.ts";
import * as muted from "./muted_users.ts";
import * as nivasky_users from "./nivasky_users.ts";
import * as people from "./people.ts";
import * as dms from "./pm_conversations.ts";
import * as sidebar from "./sidebar_ui.ts";
import {current_user} from "./state_data.ts";
import * as streams from "./stream_data.ts";
import * as history from "./stream_topic_history.ts";
import * as unread from "./unread.ts";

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
        if (sub.is_archived) {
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
    return rows.toSorted((a, b) => b.id - a.id || a.name.localeCompare(b.name));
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
    } else {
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
        if (people.is_my_user_id(message.sender_id)) {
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
    panel.innerHTML = renderChats({is_admin: current_user.is_admin});
    nivasky_users.initialize();
    rail.prepend(panel);

    const list = panel.querySelector(":scope .nv-rows");
    const search = panel.querySelector("input");
    const title = panel.querySelector(".nv-title");
    const filters = [...panel.querySelectorAll(".nv-filters button")];
    let filter = "all";
    let choosing_contact = false;
    let signature;

    function refresh() {
        const url = current_chat_url();
        const chats = chat_rows();
        document.body.classList.toggle("nv-home", HOME_HASHES.has(window.location.hash));
        document.body.classList.toggle(
            "nv-direct",
            url.startsWith("#narrow/dm/") && !url.split("/", 3)[2].split("-", 1)[0].includes(","),
        );

        const query = search.value.trim().toLowerCase();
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
        title.textContent = show ? $t({defaultMessage: "New chat"}) : $t({defaultMessage: "Chats"});
        search.placeholder = show
            ? $t({defaultMessage: "Search people"})
            : $t({defaultMessage: "Search chats and groups"});
        search.value = "";
        refresh();
        list.scrollTop = 0;
        if (show) {
            search.focus();
        }
    }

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
    window.addEventListener("hashchange", refresh);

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
    const observer = new MutationObserver(queue_refresh);
    for (const node of document.querySelectorAll(
        "#left_sidebar_scroll_container, #message-lists-container",
    )) {
        observer.observe(node, {childList: true, subtree: true, characterData: true});
    }
    refresh();
}

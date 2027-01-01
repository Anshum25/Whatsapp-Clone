import {$} from "jquery";
import _ from "lodash";
import * as z from "zod/mini";

import render_info from "../templates/nivasky_info.hbs";
import render_info_form from "../templates/nivasky_info_form.hbs";

import * as browser_history from "./browser_history.ts";
import * as buddy_data from "./buddy_data.ts";
import * as channel from "./channel.ts";
import * as confirm_dialog from "./confirm_dialog.ts";
import * as dialog_widget from "./dialog_widget.ts";
import * as feedback_widget from "./feedback_widget.ts";
import * as hash_util from "./hash_util.ts";
import {$t} from "./i18n.ts";
import * as message_lists from "./message_lists.ts";
import * as muted_users from "./muted_users.ts";
import * as narrow_state from "./narrow_state.ts";
import * as nivasky_calls from "./nivasky_calls.ts";
import * as nivasky_channels_data from "./nivasky_channels_data.ts";
import * as peer_data from "./peer_data.ts";
import * as people from "./people.ts";
import * as rows from "./rows.ts";
import {current_user, realm} from "./state_data.ts";
import * as stream_data from "./stream_data.ts";
import * as stream_settings_api from "./stream_settings_api.ts";
import type {StreamSubscription} from "./sub_store.ts";
import * as sub_store from "./sub_store.ts";
import * as user_groups from "./user_groups.ts";
import * as user_status from "./user_status.ts";

// The side panel that describes a person or a group, like the contact info
// and group info pages of the mobile app.

type Subject = {user_id: number} | {stream_id: number};
type Attachment = {url: string; name: string; thumbnail?: string; kind: "media" | "docs" | "links"};
type Tab = Attachment["kind"];

let panel: HTMLElement | undefined;
let current: Subject | undefined;
let attachments: Attachment[] | undefined;
let media_tab: Tab | undefined;
let opener: HTMLElement | undefined;
let rendered_html = "";

const messages_schema = z.object({messages: z.array(z.object({content: z.string()}))});

function current_sub(): StreamSubscription | undefined {
    return current !== undefined && "stream_id" in current
        ? sub_store.get(current.stream_id)
        : undefined;
}

function chat_url(subject: Subject): string {
    return "user_id" in subject
        ? hash_util.pm_with_url(String(subject.user_id))
        : hash_util.by_stream_url(subject.stream_id);
}

function by_name<T extends {name: string}>(items: T[]): T[] {
    return items.toSorted((a, b) => a.name.localeCompare(b.name));
}

function person_context(user_id: number): Record<string, unknown> {
    const user = people.get_by_user_id(user_id);
    const is_me = people.is_my_user_id(user_id);
    const groups = peer_data.subscriber_data_loaded_for_user(user_id)
        ? stream_data
              .get_fetched_streams_for_user(user_id)
              .subscribed.filter((sub) => sub.subscribed && !sub.is_archived && !sub.is_broadcast)
              .map((sub) => ({
                  name: sub.name,
                  tint: nivasky_channels_data.avatar_tint(sub.name),
                  url: hash_util.by_stream_url(sub.stream_id),
              }))
        : [];
    return {
        title: $t({defaultMessage: "Contact info"}),
        name: user.full_name,
        subtitle: user.delivery_email ?? "",
        email: user.delivery_email,
        last_seen: is_me ? "" : buddy_data.user_last_seen_time_status(user_id, _.noop),
        avatar: people.small_avatar_url_for_person(user),
        tint: 0,
        about:
            user_status.get_status_text(user_id) ??
            $t({defaultMessage: "Hey there! I am using NIVASKY."}),
        role: people.get_user_type(user_id),
        can_edit: is_me,
        can_call: people.is_active_user(user_id),
        is_me,
        muted: muted_users.is_user_muted(user_id),
        has_groups: groups.length > 0,
        groups: by_name(groups),
        people_title: $t(
            {
                defaultMessage:
                    "{count, plural, one {# group in common} other {# groups in common}}",
            },
            {count: groups.length},
        ),
    };
}

function group_context(sub: StreamSubscription): Record<string, unknown> {
    const can_remove = stream_data.can_unsubscribe_others(sub);
    const members =
        stream_data.can_view_subscribers(sub) && peer_data.has_full_subscriber_data(sub.stream_id)
            ? people
                  .get_users_from_ids(peer_data.get_subscriber_ids_assert_loaded(sub.stream_id))
                  .filter((user) => !user.is_bot)
                  .map((user) => ({
                      user_id: user.user_id,
                      name: people.is_my_user_id(user.user_id)
                          ? $t({defaultMessage: "You"})
                          : user.full_name,
                      email: user.delivery_email ?? "",
                      avatar: people.small_avatar_url_for_person(user),
                      is_admin:
                          user.is_admin ||
                          user_groups.is_user_in_setting_group(
                              sub.can_administer_channel_group,
                              user.user_id,
                          ),
                      can_remove: can_remove && !people.is_my_user_id(user.user_id),
                  }))
            : [];
    const count = members.length || peer_data.get_subscriber_count(sub.stream_id, false);
    const members_label = $t(
        {defaultMessage: "{count, plural, one {# member} other {# members}}"},
        {count},
    );
    const creator =
        sub.creator_id === null ? undefined : people.maybe_get_user_by_id(sub.creator_id, true);
    const date_created = new Date(sub.date_created * 1000).toLocaleDateString([], {
        dateStyle: "medium",
    });
    return {
        is_group: true,
        title: $t({defaultMessage: "Group info"}),
        name: sub.name,
        subtitle: $t({defaultMessage: "Group"}) + " · " + members_label,
        tint: nivasky_channels_data.avatar_tint(sub.name),
        description: sub.rendered_description,
        created:
            creator === undefined
                ? $t({defaultMessage: "Created on {date_created}"}, {date_created})
                : $t(
                      {defaultMessage: "Created by {creator_name} on {date_created}"},
                      {creator_name: creator.full_name, date_created},
                  ),
        can_edit: stream_data.can_administer_channel(sub),
        can_call: sub.subscribed,
        can_add: !sub.is_archived && stream_data.can_subscribe_others(sub),
        is_member: sub.subscribed,
        muted: sub.is_muted,
        pinned: sub.pin_to_top,
        permissions_url:
            stream_data.can_administer_channel(sub) &&
            hash_util.channels_settings_edit_url(sub, "permissions"),
        people_title: members_label,
        members: members.toSorted(
            (a, b) =>
                Number(people.is_my_user_id(b.user_id)) - Number(people.is_my_user_id(a.user_id)) ||
                Number(b.is_admin) - Number(a.is_admin) ||
                a.name.localeCompare(b.name),
        ),
    };
}

function attachment_node(item: Attachment): HTMLElement {
    const link = document.createElement("a");
    link.href = item.url;
    link.target = "_blank";
    link.rel = "noopener noreferrer";
    link.title = item.name;
    if (item.thumbnail !== undefined) {
        const image = document.createElement("img");
        image.src = item.thumbnail;
        image.alt = item.name;
        image.loading = "lazy";
        link.append(image);
        return link;
    }
    link.className = "nv-row";
    const icon = document.createElement("i");
    icon.className = `zulip-icon ${item.kind === "docs" ? "zulip-icon-file-text" : "zulip-icon-link-alt"}`;
    icon.ariaHidden = "true";
    const name = document.createElement("span");
    name.className = "nv-name";
    name.textContent = item.name;
    link.append(icon, name);
    return link;
}

function show_attachments(): void {
    if (panel === undefined || attachments === undefined) {
        return;
    }
    const count = panel.querySelector(".nv-info-count");
    if (count) {
        count.textContent = String(attachments.length);
    }
    panel.querySelector(".nv-info-preview")?.replaceChildren(
        ...attachments
            .filter((item) => item.kind === "media")
            .slice(0, 3)
            .map((item) => attachment_node(item)),
    );
    const list = panel.querySelector(".nv-info-media");
    if (list) {
        const items = attachments.filter((item) => item.kind === media_tab);
        if (items.length > 0) {
            list.replaceChildren(...items.map((item) => attachment_node(item)));
        } else {
            const empty = document.createElement("p");
            empty.className = "nv-empty";
            empty.textContent = $t({defaultMessage: "Nothing here yet"});
            list.replaceChildren(empty);
        }
    }
}

export function attachments_in(content: string): Attachment[] {
    const template = document.createElement("template");
    template.innerHTML = content;
    const found = new Map<string, Attachment>();
    for (const link of template.content.querySelectorAll("a[href]")) {
        const url = link.getAttribute("href")!;
        const is_upload = url.startsWith("/user_uploads/");
        if (!is_upload && !/^https?:\/\//.test(url)) {
            continue;
        }
        const image = link.querySelector("img:not(.emoji)");
        const thumbnail = image?.getAttribute("src") ?? undefined;
        const name = link.textContent.trim() || decodeURIComponent(url.split("/").at(-1)!);
        if (is_upload && thumbnail !== undefined) {
            found.set(url, {url, name, thumbnail, kind: "media"});
        } else if (!found.has(url) && !link.closest(".message_embed, .message_inline_image")) {
            found.set(url, {url, name: is_upload ? name : url, kind: is_upload ? "docs" : "links"});
        }
    }
    return [...found.values()];
}

function load_attachments(subject: Subject): void {
    const chat =
        "user_id" in subject
            ? {operator: "dm", operand: [subject.user_id]}
            : {operator: "channel", operand: subject.stream_id};
    const found: Attachment[][] = [[], []];
    let waiting = 2;
    for (const [i, operand] of ["attachment", "link"].entries()) {
        void channel.get({
            url: "/json/messages",
            data: {
                anchor: "newest",
                num_before: 200,
                num_after: 0,
                narrow: JSON.stringify([chat, {operator: "has", operand}]),
            },
            success(data) {
                found[i] = messages_schema
                    .parse(data)
                    .messages.toReversed()
                    .flatMap((message) => attachments_in(message.content))
                    .filter((item) => (item.kind === "links") === (operand === "link"));
            },
            complete() {
                waiting -= 1;
                if (waiting === 0 && current === subject) {
                    attachments = _.uniqBy(found.flat(), "url");
                    show_attachments();
                }
            },
        });
    }
}

function render(): void {
    if (panel === undefined || current === undefined) {
        return;
    }
    const sub = current_sub();
    if ("stream_id" in current && sub === undefined) {
        close();
        return;
    }
    const context = sub
        ? group_context(sub)
        : person_context((current as {user_id: number}).user_id);
    const html = render_info({
        ...context,
        ...(media_tab !== undefined && {
            title: $t({defaultMessage: "Media, links and docs"}),
            media_open: true,
            tab: media_tab,
            tabs: [
                {key: "media", label: $t({defaultMessage: "Media"})},
                {key: "docs", label: $t({defaultMessage: "Docs"})},
                {key: "links", label: $t({defaultMessage: "Links"})},
            ].map((tab) => ({...tab, selected: tab.key === media_tab})),
        }),
    });
    if (html === rendered_html) {
        return;
    }
    rendered_html = html;
    const scroll_top = panel.querySelector(".nv-info-body")?.scrollTop ?? 0;
    panel.innerHTML = html;
    panel.querySelector(".nv-info-body")!.scrollTop = scroll_top;
    show_attachments();
}

const render_soon = _.debounce(render, 50);

export function close(): void {
    if (panel === undefined) {
        return;
    }
    const had_focus = panel.contains(document.activeElement);
    panel.remove();
    panel = undefined;
    current = undefined;
    document.body.classList.remove("nv-info-open");
    if (had_focus && opener?.isConnected) {
        opener.focus();
    }
}

async function load_people(subject: Subject): Promise<void> {
    await ("user_id" in subject
        ? peer_data.fetch_subscriptions_for_user(subject.user_id)
        : peer_data.fetch_stream_subscribers(subject.stream_id));
    if (current === subject) {
        render();
    }
}

export function open(subject: Subject, opened_from?: HTMLElement): void {
    if (panel === undefined) {
        panel = document.createElement("aside");
        panel.id = "nv-info";
        panel.tabIndex = -1;
        panel.ariaLabel = $t({defaultMessage: "Chat info"});
        document.body.append(panel);
        opener = opened_from;
    }
    current = subject;
    attachments = undefined;
    media_tab = undefined;
    rendered_html = "";
    document.body.classList.add("nv-info-open");
    render();
    panel.focus();
    load_attachments(subject);
    void load_people(subject);
}

function report_error(title_text: string, xhr: JQuery.jqXHR<unknown>): void {
    feedback_widget.show({
        title_text,
        populate($container) {
            $container.text(
                channel.xhr_error_message($t({defaultMessage: "Please try again."}), xhr),
            );
        },
    });
}

function confirm(title: string, text: string, button: string, on_click: () => void): void {
    confirm_dialog.launch({
        modal_title_text: title,
        modal_content_html: _.escape(text),
        modal_submit_button_text: button,
        on_click,
    });
}

function change_members(sub: StreamSubscription, user_ids: number[], add: boolean): void {
    const principals = JSON.stringify(user_ids);
    void (add ? channel.post : channel.del)({
        url: "/json/users/me/subscriptions",
        data: {
            subscriptions: JSON.stringify(add ? [{name: sub.name}] : [sub.name]),
            principals,
        },
        error(xhr) {
            report_error($t({defaultMessage: "Could not change the members"}), xhr);
        },
    });
}

function edit_group(sub: StreamSubscription): void {
    dialog_widget.launch({
        modal_title_text: $t({defaultMessage: "Edit group"}),
        modal_content_html: render_info_form({
            name: sub.name,
            description: sub.description,
            max_name_length: realm.max_stream_name_length,
            max_description_length: realm.max_stream_description_length,
        }),
        modal_submit_button_text: $t({defaultMessage: "Save"}),
        form_id: "nv-info-form",
        loading_spinner: true,
        validate_input: () => $<HTMLFormElement>("form#nv-info-form")[0]!.reportValidity(),
        on_click() {
            const new_name = $<HTMLInputElement>("input#nv-info-form-name").val()!.trim();
            const description = $<HTMLTextAreaElement>("textarea#nv-info-form-description")
                .val()!
                .trim();
            dialog_widget.submit_api_request(channel.patch, `/json/streams/${sub.stream_id}`, {
                ...(new_name !== sub.name && {new_name}),
                ...(description !== sub.description && {description}),
            });
        },
    });
}

function add_members(sub: StreamSubscription): void {
    const candidates = peer_data
        .potential_subscribers(sub.stream_id)
        .filter((user) => !user.is_bot && people.is_active_user(user.user_id))
        .map((user) => ({
            user_id: user.user_id,
            name: user.full_name,
            avatar: people.small_avatar_url_for_person(user),
        }));
    if (candidates.length === 0) {
        feedback_widget.show({
            title_text: $t({defaultMessage: "Add members"}),
            populate($container) {
                $container.text($t({defaultMessage: "Everyone is already in this group."}));
            },
        });
        return;
    }
    dialog_widget.launch({
        modal_title_text: $t({defaultMessage: "Add members"}),
        modal_content_html: render_info_form({people: by_name(candidates)}),
        modal_submit_button_text: $t({defaultMessage: "Add"}),
        form_id: "nv-info-form",
        on_click() {
            const user_ids = [
                ...document.querySelectorAll<HTMLInputElement>("#nv-info-form input:checked"),
            ].map((input) => Number(input.value));
            if (user_ids.length > 0) {
                change_members(sub, user_ids, true);
            }
        },
        on_shown() {
            const search = document.querySelector<HTMLInputElement>("#nv-info-search")!;
            search.focus();
            search.addEventListener("input", () => {
                const query = search.value.trim().toLowerCase();
                for (const row of document.querySelectorAll<HTMLElement>(".nv-info-pick label")) {
                    row.hidden = !row.textContent.toLowerCase().includes(query);
                }
            });
        },
    });
}

function start_call(video: boolean): void {
    if (current === undefined) {
        return;
    }
    if ("stream_id" in current) {
        nivasky_calls.call(video, current.stream_id);
    } else {
        nivasky_calls.call(video, undefined, JSON.stringify([current.user_id]));
    }
}

function handle_group_action(action: string, sub: StreamSubscription, button: HTMLElement): void {
    switch (action) {
        case "edit":
            edit_group(sub);
            break;
        case "add":
            add_members(sub);
            break;
        case "remove": {
            const user = people.get_by_user_id(Number(button.dataset["userId"]));
            confirm(
                $t({defaultMessage: "Remove {name}?"}, {name: user.full_name}),
                $t({defaultMessage: "They will no longer get messages from this group."}),
                $t({defaultMessage: "Remove"}),
                () => {
                    change_members(sub, [user.user_id], false);
                },
            );
            break;
        }
        case "exit":
            confirm(
                $t({defaultMessage: "Exit {name}?"}, {name: sub.name}),
                $t({defaultMessage: "You will no longer get messages from this group."}),
                $t({defaultMessage: "Exit group"}),
                () => {
                    change_members(sub, [current_user.user_id], false);
                    close();
                },
            );
            break;
    }
}

function handle_person_action(action: string, user_id: number): void {
    const user = people.get_by_user_id(user_id);
    switch (action) {
        case "edit":
            close();
            browser_history.go_to_location("#settings/profile");
            break;
        case "copy-email":
            void navigator.clipboard.writeText(user.delivery_email ?? "");
            feedback_widget.show({
                title_text: $t({defaultMessage: "Email copied"}),
                populate($container) {
                    $container.text(user.delivery_email ?? "");
                },
            });
            break;
        case "mute-person":
            if (muted_users.is_user_muted(user_id)) {
                muted_users.unmute_user(user_id);
                break;
            }
            confirm(
                $t({defaultMessage: "Mute {name}?"}, {name: user.full_name}),
                $t({defaultMessage: "You will not see or be notified of their messages."}),
                $t({defaultMessage: "Mute"}),
                () => {
                    muted_users.mute_user(user_id);
                },
            );
            break;
    }
}

function handle_click(event: MouseEvent): void {
    const button = (event.target as HTMLElement).closest<HTMLElement>("[data-info]");
    if (current === undefined) {
        return;
    }
    if (button === null) {
        if ((event.target as HTMLElement).closest("a.nv-row[href^='#']")) {
            close();
        }
        return;
    }
    const sub = current_sub();
    const action = button.dataset["info"]!;
    switch (action) {
        case "close":
            close();
            return;
        case "back":
            media_tab = undefined;
            render();
            return;
        case "media":
            media_tab = "media";
            render();
            return;
        case "tab":
            media_tab = button.dataset["tab"] as Tab;
            render();
            return;
        case "message": {
            const url = chat_url(current);
            close();
            browser_history.go_to_location(url);
            return;
        }
        case "audio":
        case "video":
            start_call(action === "video");
            return;
        case "person":
            open({user_id: Number(button.dataset["userId"])});
            return;
        case "mute":
        case "pin":
            if (sub !== undefined) {
                stream_settings_api.set_stream_property(sub, {
                    property: action === "mute" ? "is_muted" : "pin_to_top",
                    value: (button as HTMLInputElement).checked,
                });
            }
            return;
    }
    if (sub !== undefined) {
        handle_group_action(action, sub, button);
    } else if ("user_id" in current) {
        handle_person_action(action, current.user_id);
    }
}

// The person whose name or photo was clicked in a chat, if any.
function clicked_person(target: HTMLElement): number | undefined {
    const mention = target.closest<HTMLElement>("#main_div .user-mention");
    if (mention) {
        return Number.parseInt(mention.dataset["userId"] ?? "", 10);
    }
    if (target.closest("#main_div .sender_name, #main_div .inline-profile-picture-wrapper")) {
        const $row = $(target).closest(".message_row");
        return message_lists.current?.get(rows.id($row))?.sender_id;
    }
    return undefined;
}

function open_current_chat(title: HTMLElement): void {
    const sub = narrow_state.stream_sub();
    if (sub !== undefined) {
        open({stream_id: sub.stream_id}, title);
        return;
    }
    const user_ids = narrow_state.filter()?.terms_with_operator("dm")[0]?.operand ?? [];
    if (user_ids.length === 1) {
        open({user_id: user_ids[0]!}, title);
    }
}

export function initialize(): void {
    document.addEventListener(
        "click",
        (event) => {
            if (!(event.target instanceof HTMLElement)) {
                return;
            }
            if (panel?.contains(event.target)) {
                handle_click(event);
                return;
            }
            const title = event.target.closest<HTMLElement>(".nv-chat-title");
            if (title) {
                event.stopPropagation();
                open_current_chat(title);
                return;
            }
            const user_id = clicked_person(event.target);
            const user =
                user_id === undefined ? undefined : people.maybe_get_user_by_id(user_id, true);
            if (user !== undefined && !user.is_bot) {
                event.preventDefault();
                event.stopPropagation();
                open({user_id: user.user_id}, event.target);
            }
        },
        {capture: true},
    );
    document.addEventListener(
        "keydown",
        (event) => {
            if (
                event.key === "Escape" &&
                event.target instanceof Node &&
                panel?.contains(event.target)
            ) {
                event.stopPropagation();
                if (media_tab === undefined) {
                    close();
                } else {
                    media_tab = undefined;
                    render();
                }
            } else if (event.target instanceof Node && panel?.contains(event.target)) {
                // Keys pressed here are not shortcuts for the chat.
                event.stopPropagation();
            }
        },
        {capture: true},
    );
    // The panel describes what is in the chat next to it.
    window.addEventListener("hashchange", close);
    for (const name of ["nv-messages", "nv-channels", "nv-people"]) {
        window.addEventListener(name, render_soon);
    }
}

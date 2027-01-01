// Answering and forwarding messages.
import {$} from "jquery";

import render_forward from "../templates/nivasky_forward.hbs";

import * as channel from "./channel.ts";
import * as compose_paste from "./compose_paste.ts";
import * as compose_reply from "./compose_reply.ts";
import * as dialog_widget from "./dialog_widget.ts";
import * as fenced_code from "./fenced_code.ts";
import * as hash_util from "./hash_util.ts";
import {$t, $t_html} from "./i18n.ts";
import * as message_fetch_raw_content from "./message_fetch_raw_content.ts";
import * as message_store from "./message_store.ts";
import type {Message} from "./message_store.ts";
import * as nivasky_attachments from "./nivasky_attachments.ts";
import * as people from "./people.ts";
import * as pm_conversations from "./pm_conversations.ts";
import * as stream_data from "./stream_data.ts";
import * as stream_topic_history from "./stream_topic_history.ts";
import * as ui_report from "./ui_report.ts";

type Target = {
    name: string;
    avatar: string | undefined;
    url: string;
    last_message_id: number;
    data: {type: "stream" | "private"; to: string; topic: string};
};

const FORWARDED = "\u{21AA} *Forwarded*\n\n";

// Only what this person wrote or forwarded, not what they were answering.
function own_content(raw_content: string): string {
    const content = nivasky_attachments.split_quote(raw_content).rest;
    return content.startsWith(FORWARDED) ? content.slice(FORWARDED.length) : content;
}

function with_raw_content(message: Message, callback: (raw_content: string) => void): void {
    if (message.raw_content !== undefined) {
        callback(message.raw_content);
        return;
    }
    message_fetch_raw_content.get_raw_content_for_single_message({
        message_id: message.id,
        on_success: callback,
        on_error() {
            callback(message.raw_content ?? compose_paste.paste_handler_converter(message.content));
        },
        timeout_ms: 4000,
    });
}

export function reply(message_id: number, selected_text?: string): void {
    const message = message_store.get(message_id);
    if (message === undefined) {
        return;
    }
    compose_reply.respond_to_message({
        message_id,
        trigger: "popover respond",
        keep_composebox_empty: true,
    });
    const chat = window.location.hash;
    const show = (raw_content: string): void => {
        if (window.location.hash !== chat) {
            return;
        }
        const content = own_content(raw_content);
        const fence = fenced_code.get_unused_fence(content);
        const url = hash_util.by_conversation_and_time_url(message);
        // Without the server's address, the link keeps working if that changes.
        const link = url.slice(url.indexOf("#"));
        nivasky_attachments.set_reply({
            name: message.sender_full_name,
            preview: nivasky_attachments.describe(content),
            markdown:
                `@_**${message.sender_full_name}|${message.sender_id}** [said](${link}):\n` +
                `${fence}quote\n${content}\n${fence}`,
        });
        $("textarea#compose-textarea").trigger("focus");
    };
    if (selected_text === undefined) {
        with_raw_content(message, show);
    } else {
        show(selected_text);
    }
}

function get_targets(): Target[] {
    const targets: Target[] = [];
    for (const sub of stream_data.subscribed_subs()) {
        if (sub.is_archived || !stream_data.can_post_messages_in_stream(sub)) {
            continue;
        }
        targets.push({
            name: sub.name,
            avatar: undefined,
            url: hash_util.by_stream_url(sub.stream_id),
            last_message_id: stream_topic_history.get_max_message_id(sub.stream_id),
            data: {
                type: "stream",
                to: JSON.stringify([sub.stream_id]),
                topic: stream_data.can_use_empty_topic(sub.stream_id) ? "" : "General",
            },
        });
    }
    const last_direct_message = new Map(
        pm_conversations.recent
            .get()
            .map(({user_ids_string, max_message_id}) => [user_ids_string, max_message_id]),
    );
    const everyone = people.get_realm_active_human_users().map((user) => user.user_id.toString());
    const conversations = new Set([...last_direct_message.keys(), ...everyone]);
    for (const ids of conversations) {
        const user_ids = ids.split(",").map(Number);
        if (user_ids.some((id) => !people.is_person_active(id))) {
            continue;
        }
        const is_me = user_ids.length === 1 && people.is_my_user_id(user_ids[0]!);
        const name = people.format_recipients(ids, "narrow");
        targets.push({
            name: is_me ? $t({defaultMessage: "{name} (you)"}, {name}) : name,
            avatar:
                user_ids.length === 1
                    ? people.small_avatar_url_for_user_id(user_ids[0]!)
                    : undefined,
            url: hash_util.pm_with_url(ids),
            last_message_id: last_direct_message.get(ids) ?? 0,
            data: {type: "private", to: JSON.stringify(user_ids), topic: ""},
        });
    }
    return targets.toSorted(
        (a, b) => b.last_message_id - a.last_message_id || a.name.localeCompare(b.name),
    );
}

function make_forward_content(raw_content: string): string {
    // Forwarding must not notify the people and groups mentioned in the original.
    return (
        FORWARDED +
        own_content(raw_content)
            .replaceAll("@**", "@_**")
            .replaceAll(/@\*(?=[^*])/g, "@_*")
    );
}

async function send(target: Target, content: string): Promise<JQuery.jqXHR | undefined> {
    return new Promise((resolve) => {
        void channel.post({
            url: "/json/messages",
            data: {...target.data, content},
            success() {
                resolve(undefined);
            },
            error(xhr) {
                resolve(xhr);
            },
        });
    });
}

function checked_boxes(): HTMLInputElement[] {
    return [...document.querySelectorAll<HTMLInputElement>("#nv-forward-form input:checked")];
}

async function send_to_checked(targets: Target[], contents: string[]): Promise<void> {
    const boxes = checked_boxes();
    for (const box of boxes) {
        for (const content of contents) {
            const error = await send(targets[Number(box.value)]!, content);
            if (error !== undefined) {
                dialog_widget.hide_dialog_spinner();
                ui_report.error(
                    $t_html({defaultMessage: "Could not forward the message"}),
                    error,
                    $("#dialog_error"),
                );
                return;
            }
        }
        // If a later chat fails, trying again must not repeat this one.
        box.checked = false;
    }
    dialog_widget.close();
    if (boxes.length === 1) {
        window.location.hash = targets[Number(boxes[0]!.value)]!.url;
    }
}

function open_forward(raw_contents: string[]): void {
    const targets = get_targets();
    const contents = raw_contents.map((raw_content) => make_forward_content(raw_content));
    dialog_widget.launch({
        modal_title_text: $t({defaultMessage: "Forward to"}),
        modal_content_html: render_forward({
            targets,
            preview: raw_contents
                .map((raw) => nivasky_attachments.describe(own_content(raw)))
                .join(" \u{B7} "),
        }),
        modal_submit_button_text: $t({defaultMessage: "Send"}),
        id: "nv-forward-modal",
        form_id: "nv-forward-form",
        loading_spinner: true,
        validate_input: () => checked_boxes().length > 0,
        on_click() {
            void send_to_checked(targets, contents);
        },
        on_shown() {
            $("#nv-forward-search").trigger("focus");
        },
        post_render() {
            const $submit = $("#nv-forward-modal .dialog_submit_button");
            $submit.prop("disabled", true);
            $("#nv-forward-form").on("change", "input[type=checkbox]", () => {
                $submit.prop("disabled", checked_boxes().length === 0);
            });
            $("#nv-forward-search").on("input", function () {
                const query = $(this).val()!.toString().trim().toLowerCase();
                for (const row of document.querySelectorAll<HTMLElement>(".nv-forward-row")) {
                    row.hidden = !row.textContent.toLowerCase().includes(query);
                }
            });
        },
    });
}

export function forward(message_ids: number[]): void {
    const messages = message_ids.flatMap((id) => message_store.get(id) ?? []);
    const raw_contents: string[] = [];
    const next = (): void => {
        const message = messages[raw_contents.length];
        if (message === undefined) {
            if (raw_contents.length > 0) {
                open_forward(raw_contents);
            }
            return;
        }
        with_raw_content(message, (raw_content) => {
            raw_contents.push(raw_content);
            next();
        });
    };
    next();
}

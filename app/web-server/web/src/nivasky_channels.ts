import {$} from "jquery";
import * as z from "zod/mini";

import render_channel_form from "../templates/nivasky_channel_form.hbs";
import render_channel_info from "../templates/nivasky_channel_info.hbs";

import * as browser_history from "./browser_history.ts";
import * as channel from "./channel.ts";
import * as clipboard_handler from "./clipboard_handler.ts";
import * as confirm_dialog from "./confirm_dialog.ts";
import * as copied_tooltip from "./copied_tooltip.ts";
import * as dialog_widget from "./dialog_widget.ts";
import * as feedback_widget from "./feedback_widget.ts";
import * as hash_util from "./hash_util.ts";
import {$t} from "./i18n.ts";
import * as narrow_state from "./narrow_state.ts";
import * as nivasky_channels_data from "./nivasky_channels_data.ts";
import * as people from "./people.ts";
import {current_user, realm} from "./state_data.ts";
import * as stream_data from "./stream_data.ts";
import * as stream_settings_api from "./stream_settings_api.ts";
import type {StreamSubscription} from "./sub_store.ts";
import * as sub_store from "./sub_store.ts";
import * as util from "./util.ts";

// The channel this browser window just created. Its creation event can
// arrive before or after the response to the request that created it.
let created_channel_id: number | undefined;

function maybe_open_created_channel(): void {
    if (created_channel_id === undefined || !stream_data.is_subscribed(created_channel_id)) {
        return;
    }
    const stream_id = created_channel_id;
    created_channel_id = undefined;
    browser_history.go_to_location(hash_util.by_stream_url(stream_id));
}

export function handle_channels_changed(): void {
    window.dispatchEvent(new Event("nv-channels"));
    maybe_open_created_channel();
}

function follow(sub: StreamSubscription, $button: JQuery): void {
    $button.prop("disabled", true);
    void channel.post({
        url: "/json/users/me/subscriptions",
        data: {subscriptions: JSON.stringify([{name: sub.name, color: sub.color}])},
        // On success, the button is replaced when the subscription event arrives.
        error(xhr) {
            $button.prop("disabled", false);
            feedback_widget.show({
                title_text: $t({defaultMessage: "Could not follow channel"}),
                populate($container) {
                    $container.text(
                        channel.xhr_error_message($t({defaultMessage: "Please try again."}), xhr),
                    );
                },
            });
        },
    });
}

function confirm_unfollow(sub: StreamSubscription): void {
    confirm_dialog.launch({
        modal_title_text: $t({defaultMessage: "Unfollow {name}?"}, {name: sub.name}),
        modal_content_html: util.the(
            $("<div>").append(
                $("<p>").text(
                    $t({
                        defaultMessage:
                            "New posts will not appear in your channels. You can follow it again at any time.",
                    }),
                ),
            ),
        ).innerHTML,
        modal_submit_button_text: $t({defaultMessage: "Unfollow"}),
        close_on_submit: false,
        loading_spinner: true,
        on_click() {
            dialog_widget.submit_api_request(channel.del, "/json/users/me/subscriptions", {
                subscriptions: JSON.stringify([sub.name]),
            });
        },
    });
}

function confirm_delete(sub: StreamSubscription): void {
    confirm_dialog.launch({
        modal_title_text: $t({defaultMessage: "Delete {name}?"}, {name: sub.name}),
        modal_content_html: util.the(
            $("<div>").append(
                $("<p>").text(
                    $t({
                        defaultMessage:
                            "The channel will be removed for all followers, and nobody will be able to post in it.",
                    }),
                ),
            ),
        ).innerHTML,
        modal_submit_button_text: $t({defaultMessage: "Delete channel"}),
        close_on_submit: false,
        loading_spinner: true,
        on_click() {
            dialog_widget.submit_api_request(
                channel.del,
                `/json/streams/${sub.stream_id}`,
                {},
                {
                    success_continuation() {
                        if (narrow_state.stream_id() === sub.stream_id) {
                            browser_history.go_to_location("#");
                        }
                    },
                },
            );
        },
    });
}

async function copy_link(sub: StreamSubscription, $button: JQuery): Promise<void> {
    const url = new URL(hash_util.by_stream_url(sub.stream_id), realm.realm_url);
    await clipboard_handler.copy_link_to_clipboard(url.href);
    copied_tooltip.show_copied_confirmation(util.the($button));
}

function toggle_notifications(sub: StreamSubscription): void {
    const value = !nivasky_channels_data.notifications_on(sub.stream_id);
    const stream_id = sub.stream_id;
    stream_settings_api.bulk_set_stream_property([
        {stream_id, property: "desktop_notifications", value},
        {stream_id, property: "audible_notifications", value},
        {stream_id, property: "push_notifications", value},
    ]);
}

function open_info(sub: StreamSubscription): void {
    const creator =
        sub.creator_id === null ? undefined : people.maybe_get_user_by_id(sub.creator_id, true);
    dialog_widget.launch({
        modal_title_text: $t({defaultMessage: "Channel info"}),
        modal_content_html: render_channel_info({
            ...nivasky_channels_data.get_header(sub),
            rendered_description: sub.rendered_description,
            creator_name: creator?.full_name,
            date_created: new Date(sub.date_created * 1000).toLocaleDateString([], {
                dateStyle: "medium",
            }),
            settings_url: hash_util.channels_settings_edit_url(sub, "general"),
            can_edit: stream_data.can_administer_channel(sub),
            can_delete: stream_data.can_archive_stream(sub),
        }),
        modal_submit_button_text: $t({defaultMessage: "Close"}),
        close_on_submit: true,
        single_footer_button: true,
        on_click() {
            // The only footer button closes the dialog.
        },
    });
}

function open_create(): void {
    dialog_widget.launch({
        modal_title_text: $t({defaultMessage: "New channel"}),
        modal_content_html: render_channel_form({
            max_name_length: realm.max_stream_name_length,
            max_description_length: realm.max_stream_description_length,
        }),
        modal_submit_button_text: $t({defaultMessage: "Create channel"}),
        form_id: "nv-channel-form",
        loading_spinner: true,
        validate_input() {
            return util.the($<HTMLFormElement>("form#nv-channel-form")).reportValidity();
        },
        on_click() {
            dialog_widget.submit_api_request(
                channel.post,
                "/json/channels/create",
                {
                    name: $<HTMLInputElement>("input#nv-channel-name").val()!.trim(),
                    description: $<HTMLTextAreaElement>("textarea#nv-channel-description")
                        .val()!
                        .trim(),
                    subscribers: JSON.stringify([current_user.user_id]),
                    is_broadcast: JSON.stringify(true),
                },
                {
                    success_continuation(response) {
                        created_channel_id = z.object({id: z.number()}).parse(response).id;
                        maybe_open_created_channel();
                    },
                },
            );
        },
        on_shown() {
            $("#nv-channel-name").trigger("focus");
        },
    });
}

export function initialize(): void {
    function on_channel_click(
        selector: string,
        handler: (sub: StreamSubscription, $button: JQuery) => void,
    ): void {
        $("body").on("click", selector, function (this: HTMLElement, e) {
            e.preventDefault();
            e.stopPropagation();
            const sub = sub_store.get(Number.parseInt($(this).attr("data-stream-id")!, 10));
            if (sub !== undefined) {
                handler(sub, $(this));
            }
        });
    }

    on_channel_click(".nv-follow", follow);
    on_channel_click(".nv-channel-notifications", toggle_notifications);
    on_channel_click(".nv-channel-info-open", open_info);
    on_channel_click(".nv-unfollow", (sub) => {
        dialog_widget.close(() => {
            confirm_unfollow(sub);
        });
    });
    on_channel_click(".nv-channel-delete", (sub) => {
        dialog_widget.close(() => {
            confirm_delete(sub);
        });
    });
    on_channel_click(".nv-channel-copy-link", (sub, $button) => {
        void copy_link(sub, $button);
    });
    $("body").on("click", ".nv-channel-edit", () => {
        dialog_widget.close();
    });
    $("body").on("click", ".nv-channel-create", (e) => {
        e.preventDefault();
        e.stopPropagation();
        open_create();
    });
}

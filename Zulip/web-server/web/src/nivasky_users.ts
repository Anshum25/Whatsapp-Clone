import {$} from "jquery";

import render_user_form from "../templates/nivasky_user_form.hbs";

import * as channel from "./channel.ts";
import * as dialog_widget from "./dialog_widget.ts";
import {$t} from "./i18n.ts";
import * as people from "./people.ts";
import * as popovers from "./popovers.ts";
import {current_user} from "./state_data.ts";

const ALPHABET = "abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789";

function generate_password(): string {
    // Rejecting high values keeps every character equally likely.
    const limit = 256 - (256 % ALPHABET.length);
    let password = "";
    while (password.length < 16) {
        const random_bytes = crypto.getRandomValues(new Uint8Array(32));
        for (const byte of random_bytes) {
            if (byte < limit && password.length < 16) {
                password += ALPHABET[byte % ALPHABET.length];
            }
        }
    }
    return password;
}

function field(id: string): string {
    return $<HTMLInputElement>(`input#${id}`).val()!.trim();
}

function form_is_valid(): boolean {
    return $<HTMLFormElement>("form#nv-user-form")[0]!.reportValidity();
}

export function open_add_user(): void {
    dialog_widget.launch({
        modal_title_text: $t({defaultMessage: "Add user"}),
        modal_content_html: render_user_form({is_reset: false, password: generate_password()}),
        modal_submit_button_text: $t({defaultMessage: "Add user"}),
        form_id: "nv-user-form",
        loading_spinner: true,
        validate_input: form_is_valid,
        on_click() {
            dialog_widget.submit_api_request(channel.post, "/json/users", {
                full_name: field("nv-user-name"),
                email: field("nv-user-email"),
                password: field("nv-user-password"),
            });
        },
        on_shown() {
            $("#nv-user-name").trigger("focus");
        },
    });
}

export function open_reset_password(): void {
    const users = people
        .get_realm_active_human_users()
        .filter((user) => current_user.is_owner || !user.is_owner)
        .map((user) => ({
            user_id: user.user_id,
            full_name: user.full_name,
            email: user.delivery_email ?? user.email,
        }))
        .toSorted((a, b) => a.full_name.localeCompare(b.full_name));
    dialog_widget.launch({
        modal_title_text: $t({defaultMessage: "Reset password"}),
        modal_content_html: render_user_form({
            is_reset: true,
            users,
            password: generate_password(),
        }),
        modal_submit_button_text: $t({defaultMessage: "Reset password"}),
        form_id: "nv-user-form",
        loading_spinner: true,
        validate_input: form_is_valid,
        on_click() {
            const user_id = document.querySelector<HTMLSelectElement>("#nv-user-id")!.value;
            dialog_widget.submit_api_request(
                channel.post,
                `/json/users/${encodeURIComponent(user_id)}/password`,
                {password: field("nv-user-password")},
            );
        },
    });
}

export function initialize(): void {
    $("body").on("click", ".nv-add-user", (e) => {
        e.preventDefault();
        e.stopPropagation();
        popovers.hide_all();
        open_add_user();
    });
    $("body").on("click", ".nv-reset-password", (e) => {
        e.preventDefault();
        e.stopPropagation();
        open_reset_password();
    });
}

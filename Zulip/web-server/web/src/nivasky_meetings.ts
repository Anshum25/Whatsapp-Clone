import {tz} from "@date-fns/tz";
import {addMinutes, format, startOfHour} from "date-fns";
import {$} from "jquery";
import assert from "minimalistic-assert";
import * as z from "zod/mini";

import render_meeting_form from "../templates/nivasky_meeting_form.hbs";
import render_meeting_info from "../templates/nivasky_meeting_info.hbs";
import render_meeting_list from "../templates/nivasky_meeting_list.hbs";

import * as browser_history from "./browser_history.ts";
import * as channel from "./channel.ts";
import * as clipboard_handler from "./clipboard_handler.ts";
import * as confirm_dialog from "./confirm_dialog.ts";
import * as copied_tooltip from "./copied_tooltip.ts";
import * as dialog_widget from "./dialog_widget.ts";
import * as feedback_widget from "./feedback_widget.ts";
import {$t, $t_html} from "./i18n.ts";
import * as modals from "./modals.ts";
import * as narrow_state from "./narrow_state.ts";
import {avatar_initial, avatar_tint} from "./nivasky_channels_data.ts";
import * as cards from "./nivasky_meeting_card.ts";
import * as meetings_data from "./nivasky_meetings_data.ts";
import type {Meeting, MeetingRepeat} from "./nivasky_meetings_data.ts";
import * as people from "./people.ts";
import {current_user, realm} from "./state_data.ts";
import * as stream_data from "./stream_data.ts";
import * as timerender from "./timerender.ts";
import * as ui_report from "./ui_report.ts";
import * as util from "./util.ts";

// How often to check whether a meeting can now be joined or is over.
const REFRESH_INTERVAL_MS = 15 * 1000;

const DURATIONS = [15, 30, 45, 60, 90, 120, 180, 240, 480];

const meeting_response_schema = z.object({meeting: meetings_data.meeting_schema});

const meeting_event_schema = z.discriminatedUnion("op", [
    z.object({
        type: z.literal("meeting"),
        op: z.literal("update"),
        meeting: meetings_data.meeting_schema,
    }),
    z.object({type: z.literal("meeting"), op: z.literal("remove"), meeting_id: z.number()}),
]);

let is_loaded = false;
let is_loading = false;
// Set when the data being loaded may already be out of date.
let must_reload = false;
let meeting_id_to_open: number | undefined;
let open_info_dialog: {dialog_id: string; meeting_id: number} | undefined;
let subscribed_stream_ids = "";

function get_subscribed_stream_ids(): string {
    return stream_data
        .subscribed_stream_ids()
        .toSorted((a, b) => a - b)
        .join(",");
}

function show_error(title: string, message: string): void {
    feedback_widget.show({
        title_text: title,
        populate($container) {
            $container.text(message);
        },
    });
}

function get_error_message(xhr: JQuery.jqXHR<unknown>): string {
    return channel.xhr_error_message($t({defaultMessage: "Please try again."}), xhr);
}

function update_ui(): void {
    cards.update_all_cards();
    update_info_dialog();
    window.dispatchEvent(new Event("nv-meetings"));
}

function load_meetings(): void {
    if (is_loading) {
        must_reload = true;
        return;
    }
    is_loading = true;
    must_reload = false;
    void channel.get({
        url: "/json/meetings",
        success(raw_data) {
            is_loading = false;
            const data = z
                .object({meetings: z.array(meetings_data.meeting_schema)})
                .parse(raw_data);
            if (must_reload) {
                load_meetings();
                return;
            }
            is_loaded = true;
            meetings_data.set_meetings(data.meetings);
            update_ui();
            open_requested_meeting();
        },
        // The next regular refresh tries again.
        error() {
            is_loading = false;
        },
    });
}

export function handle_event(raw_event: unknown): void {
    const event = meeting_event_schema.parse(raw_event);
    if (is_loading) {
        must_reload = true;
    }
    if (event.op === "update") {
        meetings_data.update_meeting(event.meeting);
    } else {
        meetings_data.remove_meeting(event.meeting_id);
    }
    update_ui();
}

export function render_list(query: string): string {
    let empty_text = $t({defaultMessage: "Loading…"});
    if (query !== "") {
        empty_text = $t({defaultMessage: "Nothing found"});
    } else if (is_loaded) {
        empty_text = $t({defaultMessage: "No meetings yet"});
    }
    return render_meeting_list({
        sections: meetings_data.get_sections(query, meetings_data.current_time()),
        empty_text,
    });
}

function render_info(meeting: Meeting): string {
    const now = meetings_data.current_time();
    return render_meeting_info({
        ...meetings_data.get_view(meeting, now),
        description: meeting.description,
        group_name: meetings_data.group_name(meeting),
        attendees: meetings_data.get_attendees(meeting),
        is_over: meetings_data.is_over(meeting, now),
        can_change: meetings_data.can_change(meeting, now),
    });
}

function update_info_dialog(): void {
    if (open_info_dialog === undefined) {
        return;
    }
    const meeting = meetings_data.get(open_info_dialog.meeting_id);
    if (meeting === undefined) {
        dialog_widget.close();
        return;
    }
    const $info = $(`#${CSS.escape(open_info_dialog.dialog_id)} .nv-meeting-info`);
    const html = render_info(meeting);
    if ($info.data("html") === html) {
        return;
    }
    const $focused = $info.find(document.activeElement ?? document.body);
    const focused_class = $focused.attr("class");
    const focused_response = $focused.attr("data-response");
    $info.data("html", html).html(html);
    if (focused_class !== undefined) {
        // Keyboard users keep their place when someone else answers.
        $info
            .find(".nv-row, .nv-meeting-answer, .nv-meeting-join")
            .filter(
                (_index, element) =>
                    element.className === focused_class &&
                    $(element).attr("data-response") === focused_response,
            )
            .first()
            .trigger("focus");
    }
}

export function open_info(meeting_id: number): void {
    if (!is_loaded) {
        meeting_id_to_open = meeting_id;
        return;
    }
    const meeting = meetings_data.get(meeting_id);
    if (meeting === undefined) {
        show_error(
            $t({defaultMessage: "Could not open meeting"}),
            $t({defaultMessage: "This meeting does not exist, or you are not invited to it."}),
        );
        return;
    }
    const html = render_info(meeting);
    const dialog_id = dialog_widget.launch({
        modal_title_text: $t({defaultMessage: "Meeting"}),
        modal_content_html: util.the($("<div>").append($("<div>").addClass("nv-meeting-info")))
            .innerHTML,
        modal_submit_button_text: $t({defaultMessage: "Close"}),
        close_on_submit: true,
        single_footer_button: true,
        on_click() {
            // The only footer button closes the dialog.
        },
        on_hide() {
            open_info_dialog = undefined;
        },
    });
    $(`#${CSS.escape(dialog_id)} .nv-meeting-info`)
        .data("html", html)
        .html(html);
    open_info_dialog = {dialog_id, meeting_id};
}

function open_requested_meeting(): void {
    if (meeting_id_to_open === undefined || !is_loaded) {
        return;
    }
    const meeting_id = meeting_id_to_open;
    meeting_id_to_open = undefined;
    open_info(meeting_id);
}

function open_meeting_from_url(): void {
    const meeting_id = meetings_data.get_meeting_id_from_url(window.location.hash);
    if (meeting_id === undefined) {
        return;
    }
    // The dialog is shown over the home view, and has no address of its own.
    window.history.replaceState(null, "", browser_history.get_full_url(""));
    meeting_id_to_open = meeting_id;
    open_requested_meeting();
}

function respond(meeting: Meeting, $button: JQuery): void {
    const response = $button.attr("data-response");
    if ($button.attr("aria-pressed") === "true") {
        return;
    }
    const $answers = $button.closest(".nv-meeting-answers").find(".nv-meeting-answer");
    $answers.prop("disabled", true);
    void channel.post({
        url: `/json/meetings/${meeting.id}/response`,
        data: {response},
        success() {
            // The buttons are replaced when the event arrives.
            $answers.prop("disabled", false);
        },
        error(xhr) {
            $answers.prop("disabled", false);
            show_error($t({defaultMessage: "Could not save your answer"}), get_error_message(xhr));
        },
    });
}

// Browsers only allow opening a window while handling a click, which is
// before the server has told us the address of the call.
function open_call_window(): Window | null {
    const call_window = window.open("", "_blank");
    if (call_window !== null) {
        // The call server should not be able to control this window.
        call_window.opener = null;
        call_window.document.title = $t({defaultMessage: "Joining the meeting…"});
    }
    return call_window;
}

function join(meeting_id: number, call_window: Window | null): void {
    void channel.post({
        url: `/json/meetings/${meeting_id}/join`,
        success(raw_data) {
            const {url} = z.object({url: z.url({protocol: /^https?$/})}).parse(raw_data);
            if (call_window !== null) {
                call_window.location.replace(url);
                return;
            }
            feedback_widget.show({
                title_text: $t({defaultMessage: "Your meeting is ready"}),
                populate($container) {
                    $container.text(
                        $t({defaultMessage: "Your browser blocked the meeting window."}),
                    );
                },
                undo_button_text: $t({defaultMessage: "Open meeting"}),
                on_undo() {
                    window.open(url, "_blank", "noopener,noreferrer");
                },
            });
        },
        error(xhr) {
            call_window?.close();
            show_error($t({defaultMessage: "Could not join meeting"}), get_error_message(xhr));
        },
    });
}

function get_meeting_url(meeting: Meeting): string {
    return new URL(`#meetings/${meeting.id}`, realm.realm_url).href;
}

async function copy_link(meeting: Meeting, $button: JQuery): Promise<void> {
    await clipboard_handler.copy_link_to_clipboard(get_meeting_url(meeting));
    copied_tooltip.show_copied_confirmation(util.the($button));
}

function download_calendar_file(meeting: Meeting): void {
    const file = new Blob(
        [
            meetings_data.get_calendar_file(
                meeting,
                get_meeting_url(meeting),
                meetings_data.current_time(),
            ),
        ],
        {type: "text/calendar;charset=utf-8"},
    );
    const url = URL.createObjectURL(file);
    const link = document.createElement("a");
    link.href = url;
    link.download = "meeting.ics";
    link.click();
    // Some browsers read the file only after the click was handled.
    setTimeout(() => {
        URL.revokeObjectURL(url);
    }, 60 * 1000);
}

function confirm_change(opts: {
    title: string;
    text: string;
    button_text: string;
    url: string;
    data?: Record<string, unknown>;
}): void {
    dialog_widget.close(() => {
        confirm_dialog.launch({
            modal_title_text: opts.title,
            modal_content_html: util.the($("<div>").append($("<p>").text(opts.text))).innerHTML,
            modal_submit_button_text: opts.button_text,
            // "Cancel" would be confusing when the question is about canceling.
            modal_exit_button_text: $t({defaultMessage: "Go back"}),
            close_on_submit: false,
            loading_spinner: true,
            on_click() {
                dialog_widget.submit_api_request(channel.post, opts.url, opts.data ?? {});
            },
        });
    });
}

function confirm_cancel(meeting: Meeting): void {
    const repeats = meeting.repeat !== "never";
    confirm_change({
        title: $t({defaultMessage: "Cancel {title}?"}, {title: meeting.title}),
        text: repeats
            ? $t({
                  defaultMessage:
                      "This meeting and all its repeats will be canceled, and everyone invited will be told.",
              })
            : $t({defaultMessage: "Everyone invited will be told that it is canceled."}),
        button_text: $t({defaultMessage: "Cancel meeting"}),
        url: `/json/meetings/${meeting.id}/cancel`,
    });
}

function confirm_skip(meeting: Meeting): void {
    confirm_change({
        title: $t({defaultMessage: "Cancel only this meeting?"}),
        text: $t(
            {
                defaultMessage:
                    "{title} on {time} will be canceled. The next repeat stays, and everyone invited will be told.",
            },
            {
                title: meeting.title,
                time: timerender.format_markdown_time(new Date(meeting.start_time * 1000)),
            },
        ),
        button_text: $t({defaultMessage: "Cancel this meeting"}),
        url: `/json/meetings/${meeting.id}/cancel`,
        data: {only_next: JSON.stringify(true)},
    });
}

function confirm_end(meeting: Meeting): void {
    confirm_change({
        title: $t({defaultMessage: "Mark {title} as finished?"}, {title: meeting.title}),
        text: $t({
            defaultMessage:
                "Nobody else will be able to join. People who are in the call now are not removed.",
        }),
        button_text: $t({defaultMessage: "Mark as finished"}),
        url: `/json/meetings/${meeting.id}/end`,
    });
}

function get_selected_user_ids(): number[] {
    return $<HTMLInputElement>("input.nv-meeting-invitee:checked")
        .map((_index, input) => Number.parseInt(input.value, 10))
        .toArray();
}

function update_people_count(): void {
    const count = get_selected_user_ids().length;
    $("#nv-meeting-people-count").text(
        count === 0
            ? ""
            : $t({defaultMessage: "{count, plural, one {# chosen} other {# chosen}}"}, {count}),
    );
}

function filter_people(): void {
    const query = $<HTMLInputElement>("input#nv-meeting-people-search").val()!.trim().toLowerCase();
    let found = false;
    $(".nv-meeting-option").each(function () {
        const matches = $(this).find(".nv-name").text().toLowerCase().includes(query);
        $(this).prop("hidden", !matches);
        found ||= matches;
    });
    $(".nv-meeting-nobody").prop("hidden", found);
}

function set_start_now(start_now: boolean): void {
    // Hidden fields must not stop the form from being submitted.
    $(".nv-meeting-later")
        .prop("hidden", start_now)
        .find("input, select")
        .prop("disabled", start_now);
    $(".nv-meeting-when").each(function () {
        $(this).attr("aria-pressed", String(($(this).attr("data-when") === "now") === start_now));
    });
    $("#nv-meeting-form")
        .closest(".modal__container")
        .find(".submit-button-text")
        .text(
            start_now
                ? $t({defaultMessage: "Start meeting"})
                : $t({defaultMessage: "Schedule meeting"}),
        );
}

function format_input(time: number | Date, pattern: string): string {
    return format(time, pattern, {in: tz(timerender.display_time_zone)});
}

function get_input(selector: string): string {
    const value = $(selector).val();
    assert(typeof value === "string");
    return value.trim();
}

function validate_form(): boolean {
    if (!util.the($<HTMLFormElement>("form#nv-meeting-form")).reportValidity()) {
        return false;
    }
    if (get_input("#nv-meeting-group") === "" && get_selected_user_ids().length === 0) {
        ui_report.client_error(
            $t_html({defaultMessage: "Invite at least one person or a group."}),
            $("#dialog_error"),
        );
        // The message is above the fields, which may be scrolled out of view.
        util.the($("#dialog_error")).scrollIntoView({block: "center"});
        return false;
    }
    return true;
}

export function open_form(opts: {
    meeting?: Meeting;
    start_now?: boolean;
    stream_id?: number | undefined;
    user_ids?: number[];
}): void {
    const {meeting} = opts;
    const now = new Date();
    // The next full hour that is not already about to begin.
    const default_start = startOfHour(addMinutes(now, 75));
    const start = meeting === undefined ? default_start : new Date(meeting.start_time * 1000);
    const original_date = format_input(start, "yyyy-MM-dd");
    const original_time = format_input(start, "HH:mm");
    const duration = meeting?.duration_minutes ?? 30;
    const repeat = meeting?.repeat ?? "never";
    const stream_id = meeting === undefined ? opts.stream_id : meeting.stream_id;
    const user_ids = new Set(
        meeting === undefined
            ? opts.user_ids
            : meeting.invitees
                  .filter((invitee) => invitee.invited_directly)
                  .map((invitee) => invitee.user_id),
    );
    const organizer_id = meeting?.organizer_id ?? current_user.user_id;
    const groups = stream_data
        .subscribed_subs()
        .filter((sub) => !sub.is_broadcast && !sub.is_archived)
        .map((sub) => ({
            stream_id: sub.stream_id,
            name: sub.name,
            selected: sub.stream_id === stream_id,
        }))
        .toSorted((a, b) => a.name.localeCompare(b.name));
    if (stream_id !== undefined && stream_id !== null && groups.every((group) => !group.selected)) {
        groups.push({
            stream_id,
            name:
                stream_data.get_sub_by_id(stream_id)?.name ?? $t({defaultMessage: "Private group"}),
            selected: true,
        });
    }

    function submit(): void {
        const start_now = $("#nv-meeting-date").prop("disabled") === true;
        const date = get_input("#nv-meeting-date");
        const time = get_input("#nv-meeting-time");
        const data: Record<string, unknown> = {
            title: get_input("#nv-meeting-title"),
            description: get_input("#nv-meeting-notes"),
            is_video: JSON.stringify(get_input("#nv-meeting-type") === "video"),
            duration_minutes: Number.parseInt(get_input("#nv-meeting-duration"), 10),
            invitee_ids: JSON.stringify(get_selected_user_ids()),
        };
        if (!start_now) {
            data["repeat"] = get_input("#nv-meeting-repeat");
            // Someone in another time zone who only changes the title should
            // not change when the meeting repeats.
            if (meeting === undefined || date !== original_date || time !== original_time) {
                data["start_time"] = new Date(`${date}T${time}`).getTime() / 1000;
                data["timezone"] = timerender.browser_time_zone();
            }
        }
        if (meeting !== undefined) {
            dialog_widget.submit_api_request(channel.patch, `/json/meetings/${meeting.id}`, data);
            return;
        }

        data["timezone"] = timerender.browser_time_zone();
        const group_id = get_input("#nv-meeting-group");
        if (group_id !== "") {
            data["stream_id"] = Number.parseInt(group_id, 10);
        }
        const call_window = start_now ? open_call_window() : null;
        dialog_widget.submit_api_request(channel.post, "/json/meetings", data, {
            success_continuation(raw_data) {
                const new_meeting = meeting_response_schema.parse(raw_data).meeting;
                meetings_data.update_meeting(new_meeting);
                update_ui();
                if (start_now) {
                    join(new_meeting.id, call_window);
                }
            },
            error_continuation() {
                call_window?.close();
            },
        });
    }

    dialog_widget.launch({
        modal_title_text:
            meeting === undefined
                ? $t({defaultMessage: "New meeting"})
                : $t({defaultMessage: "Edit meeting"}),
        modal_content_html: render_meeting_form({
            is_edit: meeting !== undefined,
            title:
                meeting?.title ??
                $t(
                    {defaultMessage: "Meeting with {name}"},
                    {name: people.get_full_name(current_user.user_id)},
                ),
            description: meeting?.description ?? "",
            is_video: meeting?.is_video ?? true,
            date: original_date,
            time: original_time,
            min_date: format_input(Math.min(now.getTime(), start.getTime()), "yyyy-MM-dd"),
            durations: [...new Set([...DURATIONS, duration])]
                .toSorted((a, b) => a - b)
                .map((minutes) => ({
                    minutes,
                    label: meetings_data.duration_label(minutes),
                    selected: minutes === duration,
                })),
            repeats: meetings_data.REPEAT_OPTIONS.map((value: MeetingRepeat) => ({
                value,
                label: meetings_data.repeat_label(value),
                selected: value === repeat,
            })),
            groups,
            people: people
                .get_realm_active_human_users()
                .filter((user) => user.user_id !== organizer_id)
                .map((user) => ({
                    user_id: user.user_id,
                    name: people.is_my_user_id(user.user_id)
                        ? $t({defaultMessage: "{name} (you)"}, {name: user.full_name})
                        : user.full_name,
                    initial: avatar_initial(user.full_name),
                    tint: avatar_tint(user.full_name),
                    avatar_url: people.small_avatar_url_for_user_id(user.user_id),
                    selected: user_ids.has(user.user_id),
                }))
                .toSorted(
                    (a, b) =>
                        Number(b.selected) - Number(a.selected) || a.name.localeCompare(b.name),
                ),
        }),
        modal_submit_button_text: $t({defaultMessage: "Save changes"}),
        form_id: "nv-meeting-form",
        loading_spinner: true,
        validate_input: validate_form,
        on_click: submit,
        on_shown() {
            $<HTMLInputElement>("input#nv-meeting-title").trigger("focus").trigger("select");
        },
    });
    if (meeting === undefined) {
        set_start_now(opts.start_now ?? false);
    }
    update_people_count();
}

export function initialize(): void {
    function on_meeting_click(
        selector: string,
        handler: (meeting: Meeting, $button: JQuery) => void,
    ): void {
        $("body").on("click", selector, function (this: HTMLElement, e) {
            e.preventDefault();
            e.stopPropagation();
            const meeting = meetings_data.get(Number($(this).attr("data-meeting-id")));
            if (meeting !== undefined) {
                handler(meeting, $(this));
            }
        });
    }

    on_meeting_click(".nv-meeting-open", (meeting) => {
        open_info(meeting.id);
    });
    on_meeting_click(".nv-meeting-answer", respond);
    on_meeting_click(".nv-meeting-join", (meeting) => {
        join(meeting.id, open_call_window());
    });
    on_meeting_click(".nv-meeting-copy-link", (meeting, $button) => {
        void copy_link(meeting, $button);
    });
    on_meeting_click(".nv-meeting-calendar", download_calendar_file);
    on_meeting_click(".nv-meeting-edit", (meeting) => {
        dialog_widget.close(() => {
            open_form({meeting});
        });
    });
    on_meeting_click(".nv-meeting-end", confirm_end);
    on_meeting_click(".nv-meeting-skip", confirm_skip);
    on_meeting_click(".nv-meeting-cancel", confirm_cancel);

    $("body").on("click", ".nv-meeting-new", function (this: HTMLElement, e) {
        e.preventDefault();
        e.stopPropagation();
        open_form({start_now: $(this).attr("data-when") === "now"});
    });
    $("body").on("click", ".nv-meeting-from-chat", (e) => {
        e.preventDefault();
        e.stopPropagation();
        const invitees = meetings_data.get_chat_invitees(narrow_state.filter());
        if (invitees !== undefined) {
            open_form({...invitees, start_now: true});
        }
    });
    $("body").on("click", ".nv-meeting-when", function (this: HTMLElement, e) {
        e.preventDefault();
        set_start_now($(this).attr("data-when") === "now");
    });
    $("body").on("change", ".nv-meeting-invitee", update_people_count);
    $("body").on("input", "#nv-meeting-people-search", filter_people);
    $("body").on("keydown", "#nv-meeting-people-search", (e) => {
        if (e.key === "Enter") {
            // Searching should not submit the form.
            e.preventDefault();
        }
    });
    // Following such a link in the usual way would leave the current chat.
    $("body").on("click", "a", function (this: HTMLAnchorElement, e) {
        const meeting_id =
            this.origin === window.location.origin
                ? meetings_data.get_meeting_id_from_url(this.hash)
                : undefined;
        // Leave opening the link in another tab to the browser.
        if (meeting_id === undefined || e.ctrlKey || e.metaKey || e.shiftKey) {
            return;
        }
        e.preventDefault();
        e.stopPropagation();
        if (!modals.any_active()) {
            open_info(meeting_id);
        }
    });
    window.addEventListener("hashchange", open_meeting_from_url);

    // Joining or leaving a group changes which meetings the user can see.
    subscribed_stream_ids = get_subscribed_stream_ids();
    window.addEventListener("nv-channels", () => {
        const new_stream_ids = get_subscribed_stream_ids();
        if (new_stream_ids !== subscribed_stream_ids) {
            subscribed_stream_ids = new_stream_ids;
            load_meetings();
        }
    });

    setInterval(() => {
        if (is_loaded) {
            update_ui();
        } else {
            load_meetings();
        }
    }, REFRESH_INTERVAL_MS);
    load_meetings();
    open_meeting_from_url();
}

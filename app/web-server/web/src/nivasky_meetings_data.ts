import {tz} from "@date-fns/tz";
import {addMinutes, differenceInCalendarDays, format, getDate, getDay} from "date-fns";
import * as z from "zod/mini";

import type {Filter} from "./filter.ts";
import {$t} from "./i18n.ts";
import {avatar_initial, avatar_tint} from "./nivasky_channels_data.ts";
import * as people from "./people.ts";
import * as settings_data from "./settings_data.ts";
import {current_user} from "./state_data.ts";
import * as stream_data from "./stream_data.ts";
import * as sub_store from "./sub_store.ts";
import * as timerender from "./timerender.ts";

const response_schema = z.enum(["pending", "accepted", "maybe", "declined"]);
const repeat_schema = z.enum(["never", "daily", "weekdays", "weekly", "monthly"]);

export const meeting_schema = z.object({
    id: z.number(),
    organizer_id: z.number(),
    stream_id: z.nullable(z.number()),
    title: z.string(),
    description: z.string(),
    is_video: z.boolean(),
    status: z.enum(["scheduled", "canceled", "ended"]),
    start_time: z.number(),
    duration_minutes: z.number(),
    repeat: repeat_schema,
    timezone: z.string(),
    opens_at: z.number(),
    closes_at: z.number(),
    invitees: z.array(
        z.object({
            user_id: z.number(),
            response: response_schema,
            invited_directly: z.boolean(),
        }),
    ),
});

export type Meeting = z.infer<typeof meeting_schema>;
export type MeetingResponse = z.infer<typeof response_schema>;
export type MeetingRepeat = z.infer<typeof repeat_schema>;

export const REPEAT_OPTIONS = repeat_schema.options;

type MeetingAttendee = {
    user_id: number;
    name: string;
    initial: string;
    tint: number;
    avatar_url: string | undefined;
    is_organizer: boolean;
    response: MeetingResponse;
    response_label: string;
};

export type MeetingView = {
    meeting_id: number;
    title: string;
    is_video: boolean;
    time_label: string;
    repeat_label: string | undefined;
    invited_label: string;
    going_label: string;
    status_label: string | undefined;
    is_canceled: boolean;
    is_live: boolean;
    can_join: boolean;
    join_hint: string | undefined;
    can_respond: boolean;
    needs_answer: boolean;
    accepted: boolean;
    maybe: boolean;
    declined: boolean;
};

export type MeetingSection = {
    title: string;
    meetings: MeetingView[];
};

const meetings = new Map<number, Meeting>();

export function set_meetings(new_meetings: Meeting[]): void {
    meetings.clear();
    for (const meeting of new_meetings) {
        meetings.set(meeting.id, meeting);
    }
}

export function update_meeting(meeting: Meeting): void {
    meetings.set(meeting.id, meeting);
}

export function remove_meeting(meeting_id: number): void {
    meetings.delete(meeting_id);
}

export function get(meeting_id: number): Meeting | undefined {
    return meetings.get(meeting_id);
}

export function get_meeting_id_from_url(url: string): number | undefined {
    const match = /^#meetings\/(\d{1,15})$/.exec(url);
    return match ? Number.parseInt(match[1]!, 10) : undefined;
}

export function current_time(): number {
    return Date.now() / 1000;
}

function end_time(meeting: Meeting): number {
    return meeting.start_time + meeting.duration_minutes * 60;
}

export function is_over(meeting: Meeting, now: number): boolean {
    return meeting.status !== "scheduled" || now >= meeting.closes_at;
}

export function is_open(meeting: Meeting, now: number): boolean {
    return !is_over(meeting, now) && now >= meeting.opens_at;
}

// Late meetings can still be joined for a while after their planned end,
// but they should not be listed as if they were still going on.
function is_past(meeting: Meeting, now: number): boolean {
    return is_over(meeting, now) || now >= end_time(meeting);
}

export function is_organizer(meeting: Meeting): boolean {
    return people.is_my_user_id(meeting.organizer_id);
}

export function can_change(meeting: Meeting, now: number): boolean {
    return !is_over(meeting, now) && (is_organizer(meeting) || current_user.is_admin);
}

export function my_response(meeting: Meeting): MeetingResponse {
    if (is_organizer(meeting)) {
        return "accepted";
    }
    return (
        meeting.invitees.find((invitee) => people.is_my_user_id(invitee.user_id))?.response ??
        "pending"
    );
}

function needs_answer(meeting: Meeting, now: number): boolean {
    return !is_past(meeting, now) && my_response(meeting) === "pending";
}

export function pending_count(now: number): number {
    return meetings
        .values()
        .filter((meeting) => needs_answer(meeting, now))
        .toArray().length;
}

function user_name(user_id: number): string {
    if (people.is_my_user_id(user_id)) {
        return $t({defaultMessage: "You"});
    }
    return (
        people.maybe_get_user_by_id(user_id, true)?.full_name ??
        $t({defaultMessage: "Unknown user"})
    );
}

export function group_name(meeting: Meeting): string | undefined {
    if (meeting.stream_id === null) {
        return undefined;
    }
    return sub_store.get(meeting.stream_id)?.name ?? $t({defaultMessage: "Private group"});
}

function format_time(timestamp: number): string {
    return timerender.get_localized_date_or_time_for_format(new Date(timestamp * 1000), "time");
}

function day_label(timestamp: number, now: number): string {
    const date = new Date(timestamp * 1000);
    const days_left = differenceInCalendarDays(date, new Date(now * 1000), {
        in: timerender.display_tz,
    });
    switch (days_left) {
        case 0:
            return $t({defaultMessage: "Today"});
        case 1:
            return $t({defaultMessage: "Tomorrow"});
        case -1:
            return $t({defaultMessage: "Yesterday"});
        default:
            return timerender.get_localized_date_or_time_for_format(date, "weekday_dayofyear_year");
    }
}

export function time_label(meeting: Meeting, now: number): string {
    return $t(
        {defaultMessage: "{day}, {start} – {end}"},
        {
            day: day_label(meeting.start_time, now),
            start: format_time(meeting.start_time),
            end: format_time(end_time(meeting)),
        },
    );
}

export function repeat_label(repeat: MeetingRepeat): string {
    switch (repeat) {
        case "never":
            return $t({defaultMessage: "Does not repeat"});
        case "daily":
            return $t({defaultMessage: "Every day"});
        case "weekdays":
            return $t({defaultMessage: "Monday to Friday"});
        case "weekly":
            return $t({defaultMessage: "Every week"});
        default:
            return $t({defaultMessage: "Every month"});
    }
}

export function duration_label(minutes: number): string {
    const hours = Math.floor(minutes / 60);
    const rest = minutes % 60;
    if (hours === 0) {
        return $t({defaultMessage: "{rest, plural, one {# minute} other {# minutes}}"}, {rest});
    }
    if (rest === 0) {
        return $t({defaultMessage: "{hours, plural, one {# hour} other {# hours}}"}, {hours});
    }
    return $t({defaultMessage: "{hours} h {rest} min"}, {hours, rest});
}

function response_label(response: MeetingResponse): string {
    switch (response) {
        case "accepted":
            return $t({defaultMessage: "Going"});
        case "maybe":
            return $t({defaultMessage: "Maybe"});
        case "declined":
            return $t({defaultMessage: "Not going"});
        default:
            return $t({defaultMessage: "No answer yet"});
    }
}

function invited_label(meeting: Meeting): string {
    const names = [];
    const group = group_name(meeting);
    if (group !== undefined) {
        names.push(group);
    }
    if (!is_organizer(meeting)) {
        names.push(user_name(meeting.organizer_id));
    }
    const direct_invitees = meeting.invitees.filter(
        (invitee) => invitee.invited_directly && !people.is_my_user_id(invitee.user_id),
    );
    names.push(...direct_invitees.map((invitee) => user_name(invitee.user_id)));

    const shown_names = names.slice(0, 2).join(", ");
    const count = names.length - 2;
    return count > 0
        ? $t(
              {
                  defaultMessage:
                      "{shown_names} and {count, plural, one {# other} other {# others}}",
              },
              {shown_names, count},
          )
        : shown_names;
}

function status_label(meeting: Meeting, now: number): string | undefined {
    if (meeting.status === "canceled") {
        return $t({defaultMessage: "Canceled"});
    }
    if (is_over(meeting, now)) {
        return $t({defaultMessage: "Ended"});
    }
    if (now >= end_time(meeting)) {
        return undefined;
    }
    if (now >= meeting.start_time) {
        return $t({defaultMessage: "Happening now"});
    }
    if (now >= meeting.opens_at) {
        return $t({defaultMessage: "Starting soon"});
    }
    return undefined;
}

export function get_view(meeting: Meeting, now: number): MeetingView {
    const over = is_over(meeting, now);
    const can_join = is_open(meeting, now);
    const response = my_response(meeting);
    // The organizer is also going.
    const going_count =
        1 + meeting.invitees.filter((invitee) => invitee.response === "accepted").length;
    return {
        meeting_id: meeting.id,
        title: meeting.title,
        is_video: meeting.is_video,
        time_label: time_label(meeting, now),
        repeat_label: meeting.repeat === "never" ? undefined : repeat_label(meeting.repeat),
        invited_label: invited_label(meeting),
        going_label: $t({defaultMessage: "{going_count} going"}, {going_count}),
        status_label: status_label(meeting, now),
        is_canceled: meeting.status === "canceled",
        is_live: can_join && now < end_time(meeting),
        can_join,
        join_hint:
            over || can_join
                ? undefined
                : $t(
                      {defaultMessage: "You can join from {time}."},
                      {time: format_time(meeting.opens_at)},
                  ),
        can_respond: !over && !is_organizer(meeting),
        needs_answer: needs_answer(meeting, now),
        accepted: response === "accepted",
        maybe: response === "maybe",
        declined: response === "declined",
    };
}

export function get_attendees(meeting: Meeting): MeetingAttendee[] {
    const order: MeetingResponse[] = ["accepted", "maybe", "pending", "declined"];
    const attendees = meeting.invitees
        .toSorted((a, b) => order.indexOf(a.response) - order.indexOf(b.response))
        .map(({user_id, response}) => ({user_id, response, is_organizer: false}));
    return [
        {user_id: meeting.organizer_id, response: "accepted" as const, is_organizer: true},
        ...attendees,
    ].map((attendee) => ({
        ...attendee,
        name: user_name(attendee.user_id),
        initial: avatar_initial(user_name(attendee.user_id)),
        tint: avatar_tint(user_name(attendee.user_id)),
        avatar_url:
            people.maybe_get_user_by_id(attendee.user_id, true) === undefined
                ? undefined
                : people.small_avatar_url_for_user_id(attendee.user_id),
        response_label: attendee.is_organizer
            ? $t({defaultMessage: "Organizer"})
            : response_label(attendee.response),
    }));
}

function matches_search(meeting: Meeting, query: string): boolean {
    const user_ids = [meeting.organizer_id, ...meeting.invitees.map((invitee) => invitee.user_id)];
    return [
        meeting.title,
        group_name(meeting) ?? "",
        ...user_ids.map((user_id) => user_name(user_id)),
    ].some((text) => text.toLowerCase().includes(query));
}

export function get_sections(query: string, now: number): MeetingSection[] {
    const matches = meetings
        .values()
        .filter((meeting) => matches_search(meeting, query.trim().toLowerCase()))
        .toArray()
        .toSorted((a, b) => a.start_time - b.start_time || a.id - b.id);
    const live: MeetingView[] = [];
    const today: MeetingView[] = [];
    const upcoming: MeetingView[] = [];
    const past: MeetingView[] = [];
    for (const meeting of matches) {
        const view = get_view(meeting, now);
        const starts_today =
            differenceInCalendarDays(new Date(meeting.start_time * 1000), new Date(now * 1000), {
                in: timerender.display_tz,
            }) === 0;
        if (is_past(meeting, now)) {
            past.unshift(view);
        } else if (view.is_live) {
            live.push(view);
        } else if (starts_today) {
            today.push(view);
        } else {
            upcoming.push(view);
        }
    }
    return [
        {title: $t({defaultMessage: "Now"}), meetings: live},
        {title: $t({defaultMessage: "Today"}), meetings: today},
        {title: $t({defaultMessage: "Upcoming"}), meetings: upcoming},
        {title: $t({defaultMessage: "Past"}), meetings: past},
    ].filter((section) => section.meetings.length > 0);
}

// The group or people that a meeting started from the current chat is for.
export function get_chat_invitees(
    filter: Filter | undefined,
): {stream_id: number | undefined; user_ids: number[]} | undefined {
    if (filter === undefined || !settings_data.user_can_create_call_links()) {
        return undefined;
    }
    const channel_term = filter.terms_with_operator("channel")[0];
    if (channel_term !== undefined) {
        const sub = stream_data.get_sub_by_id_string(channel_term.operand);
        if (sub === undefined || !sub.subscribed || sub.is_broadcast || sub.is_archived) {
            return undefined;
        }
        return {stream_id: sub.stream_id, user_ids: []};
    }
    const dm_term = filter.terms_with_operator("dm")[0];
    if (dm_term !== undefined) {
        const user_ids = dm_term.operand.filter(
            (user_id) =>
                !people.is_my_user_id(user_id) &&
                people.is_active_user(user_id) &&
                !people.is_valid_bot_user(user_id),
        );
        return user_ids.length === 0 ? undefined : {stream_id: undefined, user_ids};
    }
    return undefined;
}

function escape_calendar_text(text: string): string {
    return text
        .replaceAll("\\", "\\\\")
        .replaceAll(";", String.raw`\;`)
        .replaceAll(",", String.raw`\,`)
        .replaceAll(/\r\n|\r|\n/g, String.raw`\n`);
}

// Calendar files may not have lines of more than 75 bytes; a longer line
// continues after a line break and a space.
function fold_calendar_line(line: string): string {
    const encoder = new TextEncoder();
    let folded = "";
    let line_bytes = 0;
    for (const character of line) {
        const character_bytes = encoder.encode(character).length;
        if (line_bytes + character_bytes > 75) {
            folded += "\r\n ";
            line_bytes = 1;
        }
        folded += character;
        line_bytes += character_bytes;
    }
    return folded;
}

function get_calendar_repeat_rule(meeting: Meeting): string | undefined {
    const time_zone = tz(meeting.timezone);
    switch (meeting.repeat) {
        case "never":
            return undefined;
        case "daily":
            return "FREQ=DAILY";
        case "weekdays":
            return "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR";
        case "weekly": {
            const days = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"];
            const day = getDay(new Date(meeting.start_time * 1000), {in: time_zone});
            return `FREQ=WEEKLY;BYDAY=${days[day]!}`;
        }
        default: {
            const day = getDate(new Date(meeting.start_time * 1000), {in: time_zone});
            if (day <= 28) {
                return `FREQ=MONTHLY;BYMONTHDAY=${day}`;
            }
            // In a shorter month, the meeting is on the last day.
            const days = Array.from({length: day - 27}, (_value, index) => 28 + index);
            return `FREQ=MONTHLY;BYMONTHDAY=${days.join(",")};BYSETPOS=-1`;
        }
    }
}

export function get_calendar_file(meeting: Meeting, url: string, now: number): string {
    const utc_time = (date: Date): string => format(date, "yyyyMMdd'T'HHmmss'Z'", {in: tz("UTC")});
    const start = new Date(meeting.start_time * 1000);
    const end = addMinutes(start, meeting.duration_minutes);
    const repeat_rule = get_calendar_repeat_rule(meeting);
    let time_lines;
    if (repeat_rule === undefined) {
        time_lines = [`DTSTART:${utc_time(start)}`, `DTEND:${utc_time(end)}`];
    } else {
        // A repeating meeting keeps its local time when the clocks change.
        const local_time = (date: Date): string =>
            format(date, "yyyyMMdd'T'HHmmss", {in: tz(meeting.timezone)});
        time_lines = [
            `DTSTART;TZID=${meeting.timezone}:${local_time(start)}`,
            `DTEND;TZID=${meeting.timezone}:${local_time(end)}`,
            `RRULE:${repeat_rule}`,
        ];
    }
    const description = meeting.description === "" ? url : `${meeting.description}\n\n${url}`;
    return [
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "PRODID:-//NIVASKY//Meetings//EN",
        "BEGIN:VEVENT",
        `UID:nivasky-meeting-${meeting.id}@${new URL(url).hostname}`,
        `DTSTAMP:${utc_time(new Date(now * 1000))}`,
        ...time_lines,
        `SUMMARY:${escape_calendar_text(meeting.title)}`,
        `DESCRIPTION:${escape_calendar_text(description)}`,
        `URL:${url}`,
        "BEGIN:VALARM",
        "ACTION:DISPLAY",
        `DESCRIPTION:${escape_calendar_text(meeting.title)}`,
        "TRIGGER:-PT10M",
        "END:VALARM",
        "END:VEVENT",
        "END:VCALENDAR",
        "",
    ]
        .map((line) => fold_calendar_line(line))
        .join("\r\n");
}

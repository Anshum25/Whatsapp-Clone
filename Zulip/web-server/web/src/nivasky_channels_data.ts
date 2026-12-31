import {$t} from "./i18n.ts";
import * as peer_data from "./peer_data.ts";
import * as stream_data from "./stream_data.ts";
import type {StreamSubscription} from "./sub_store.ts";
import {user_settings} from "./user_settings.ts";

export type ChannelHeader = {
    stream_id: number;
    name: string;
    initial: string;
    tint: number;
    followers: string;
    following: boolean;
    can_follow: boolean;
    notifications_on: boolean;
};

export function avatar_initial(name: string): string {
    return String.fromCodePoint(name.codePointAt(0)!).toUpperCase();
}

export function avatar_tint(name: string): number {
    return name.codePointAt(0)! % 5;
}

export function follower_label(stream_id: number): string {
    const count = peer_data.get_subscriber_count(stream_id);
    const formatted_count = new Intl.NumberFormat(user_settings.default_language, {
        notation: "compact",
        maximumFractionDigits: 1,
    }).format(count);
    return $t(
        {
            defaultMessage: "{count, plural, one {# follower} other {{formatted_count} followers}}",
        },
        {count, formatted_count},
    );
}

export function followed_channels(): StreamSubscription[] {
    return stream_data.subscribed_subs().filter((sub) => sub.is_broadcast && !sub.is_archived);
}

export function channels_to_discover(): StreamSubscription[] {
    return stream_data
        .unsubscribed_subs()
        .filter(
            (sub) =>
                sub.is_broadcast && !sub.is_archived && stream_data.can_toggle_subscription(sub),
        )
        .toSorted(
            (a, b) =>
                peer_data.get_subscriber_count(b.stream_id) -
                    peer_data.get_subscriber_count(a.stream_id) || a.name.localeCompare(b.name),
        );
}

export function notifications_on(stream_id: number): boolean {
    return (
        stream_data.receives_notifications(stream_id, "desktop_notifications") ||
        stream_data.receives_notifications(stream_id, "push_notifications")
    );
}

export function get_header(sub: StreamSubscription): ChannelHeader {
    return {
        stream_id: sub.stream_id,
        name: sub.name,
        initial: avatar_initial(sub.name),
        tint: avatar_tint(sub.name),
        followers: follower_label(sub.stream_id),
        following: sub.subscribed,
        can_follow: !sub.is_archived && stream_data.can_toggle_subscription(sub),
        notifications_on: notifications_on(sub.stream_id),
    };
}

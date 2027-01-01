import {$} from "jquery";

import render_meeting_card from "../templates/nivasky_meeting_card.hbs";

import * as meetings_data from "./nivasky_meetings_data.ts";

// Every message about a meeting has a paragraph with a link to it. That
// paragraph is kept, but hidden while a card with the current details is
// shown after it.
const SOURCE_CLASS = "nv-meeting-source";

function focused_answer($card: JQuery): string | undefined {
    const $focused = $card.find(document.activeElement ?? document.body);
    return $focused.attr("data-response");
}

function update_card($source: JQuery): void {
    const $card = $source.next(".nv-meeting-card");
    const meeting = meetings_data.get(Number($source.attr("data-meeting-id")));
    if (meeting === undefined) {
        // The plain link is all we can show for a meeting that the user is
        // not invited to, or that is not loaded yet.
        $card.remove();
        $source.removeClass("nv-meeting-replaced");
        return;
    }
    const html = render_meeting_card(meetings_data.get_view(meeting, meetings_data.current_time()));
    if ($card.length > 0 && $source.data("card-html") === html) {
        return;
    }
    const focused_response = focused_answer($card);
    $card.remove();
    const $new_card = $(html);
    $source.addClass("nv-meeting-replaced").data("card-html", html).after($new_card);
    if (focused_response !== undefined) {
        $new_card
            .find(".nv-meeting-answer")
            .filter((_index, button) => $(button).attr("data-response") === focused_response)
            .trigger("focus");
    }
}

export function add_cards($content: JQuery): void {
    $content.find("a").each(function () {
        const meeting_id = meetings_data.get_meeting_id_from_url($(this).attr("href") ?? "");
        const $source = $(this).parent("p");
        if (meeting_id === undefined || $source.children("time").length === 0) {
            return;
        }
        $source.addClass(SOURCE_CLASS).attr("data-meeting-id", meeting_id);
        update_card($source);
    });
}

export function update_all_cards(): void {
    $(`.${SOURCE_CLASS}`).each(function () {
        update_card($(this));
    });
}

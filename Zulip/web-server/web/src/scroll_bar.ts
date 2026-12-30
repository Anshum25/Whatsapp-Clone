import {$} from "jquery";

export function set_layout_width(): void {
    // NIVASKY always fills the window.
    $("body").addClass("fluid_layout_width");
}

export function handle_overlay_scrollbars(): void {
    // If right sidebar scrollbar overlaps with browser scrollbar, move the right
    // sidebar scrollbar to the left. Done on fluid screen width and when scrollbars overlap.
    const scrollbar_width = window.innerWidth - document.documentElement.clientWidth;
    if (scrollbar_width === 0) {
        $("body").addClass("has-overlay-scrollbar");
        return;
    }

    $("body").removeClass("has-overlay-scrollbar");
}

export function initialize(): void {
    set_layout_width();
}

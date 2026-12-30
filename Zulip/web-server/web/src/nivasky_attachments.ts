// Files attached in the message box are shown as previews. Their markdown is
// added to the message only when its content is read for sending or drafts.
import {$} from "jquery";

import {$t} from "./i18n.ts";

type Attachment = {
    name: string;
    markdown: string | undefined; // undefined while uploading
    file_id: string | undefined;
    image_url: string | undefined;
    on_cancel: (() => void) | undefined;
};

const ATTACHMENT_LINE = /^!?\[([^\]\n]*)\]\((\/user_uploads\/[^\s)]+)\)$/;
const IMAGE_NAME = /\.(?:avif|gif|heic|jpe?g|png|webp)$/i;

let attachments: Attachment[] = [];

function release(attachment: Attachment): void {
    if (attachment.image_url?.startsWith("blob:")) {
        URL.revokeObjectURL(attachment.image_url);
    }
}

function changed(): void {
    render();
    // Recomputes whether the message can be sent, and saves the draft.
    $("textarea#compose-textarea").trigger("input");
}

function make_card(attachment: Attachment): HTMLElement {
    const card = document.createElement("div");
    card.className = "nv-attachment";
    card.title = attachment.name;
    card.classList.toggle("nv-uploading", attachment.markdown === undefined);

    if (attachment.image_url !== undefined) {
        const image = document.createElement("img");
        image.alt = attachment.name;
        image.src = attachment.image_url;
        card.append(image);
    } else {
        card.classList.add("nv-attachment-file");
        const type = document.createElement("b");
        type.textContent = attachment.name.includes(".")
            ? attachment.name.split(".").at(-1)!.slice(0, 4).toUpperCase()
            : $t({defaultMessage: "File"});
        const name = document.createElement("span");
        name.textContent = attachment.name;
        card.append(type, name);
    }

    const remove_button = document.createElement("button");
    remove_button.type = "button";
    remove_button.className = "zulip-icon zulip-icon-close";
    remove_button.setAttribute(
        "aria-label",
        $t({defaultMessage: "Remove {name}"}, {name: attachment.name}),
    );
    remove_button.addEventListener("click", (e) => {
        e.stopPropagation();
        attachment.on_cancel?.();
        release(attachment);
        attachments = attachments.filter((other) => other !== attachment);
        changed();
        $("textarea#compose-textarea").trigger("focus");
    });
    card.append(remove_button);
    return card;
}

function render(): void {
    const tray = document.querySelector("#nv-attachments");
    tray?.replaceChildren(...attachments.map((attachment) => make_card(attachment)));
}

export function add_upload(file_id: string, file: File, on_cancel: () => void): void {
    attachments.push({
        name: file.name,
        markdown: undefined,
        file_id,
        image_url: IMAGE_NAME.test(file.name) ? URL.createObjectURL(file) : undefined,
        on_cancel,
    });
    changed();
}

export function finish_upload(file_id: string, markdown: string): void {
    const attachment = attachments.find((attachment) => attachment.file_id === file_id);
    if (attachment !== undefined) {
        attachment.markdown = markdown;
        attachment.on_cancel = undefined;
        changed();
    }
}

export function remove_upload(file_id: string): void {
    const attachment = attachments.find((attachment) => attachment.file_id === file_id);
    if (attachment !== undefined) {
        release(attachment);
        attachments = attachments.filter((other) => other !== attachment);
        changed();
    }
}

export function clear(): void {
    for (const attachment of attachments) {
        release(attachment);
    }
    attachments = [];
    render();
}

export function add_to_text(text: string): string {
    const lines = attachments.flatMap((attachment) => attachment.markdown ?? []);
    if (lines.length === 0) {
        return text;
    }
    return [...(text.trim() === "" ? [] : [text.trimEnd()]), ...lines].join("\n");
}

// Moves attachment lines of a restored draft into the tray, and returns the rest.
export function take_from_text(content: string): string {
    clear();
    const text_lines = [];
    for (const line of content.split("\n")) {
        const match = ATTACHMENT_LINE.exec(line.trim());
        if (match === null) {
            text_lines.push(line);
            continue;
        }
        const [markdown, name, url] = match;
        attachments.push({
            name: name!,
            markdown,
            file_id: undefined,
            image_url: IMAGE_NAME.test(url!) ? url : undefined,
            on_cancel: undefined,
        });
    }
    render();
    return attachments.length === 0 ? content : text_lines.join("\n").trimEnd();
}

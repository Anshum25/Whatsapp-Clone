"""NIVASKY lockdown: only the pages and APIs that the chat apps need are served."""

import re
from collections.abc import Callable

from django.conf import settings
from django.db.models import Q
from django.http import HttpRequest, HttpResponseNotFound, HttpResponseRedirect
from django.http.response import HttpResponseBase
from django.views.debug import ExceptionReporter
from typing_extensions import override

ALLOWED_PAGES = {
    "/",
    "/login/",
    "/accounts/login/",
    "/accounts/logout/",
    "/accounts/deactivated/",
    "/accounts/accept_terms/",
    "/downloads/android/",
    "/health",
    "/thumbnail",
    "/report/csp_violations",
}
ALLOWED_PREFIXES = (
    "/json/",
    "/api/v1/",
    "/api/internal/",
    "/static/",
    "/user_uploads/",
    "/user_avatars/",
    "/avatar/",
    "/external_content/",
    "/accounts/confirm_new_email/",
    "/calls/",
)
# Parts of the allowed prefixes that nothing in the apps uses.
BLOCKED = re.compile(
    r"^/(json|api/v1)/(external/|dev_|jwt/|zulip-services|remotes/|realm/import|antispam_challenge)"
)
SECURITY_HEADERS = {
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "same-origin",
    "Permissions-Policy": "geolocation=(), payment=(), usb=()",
}


# Internal calls and health checks reach the server under its local name.
CANONICAL_HOST_EXEMPT = ("/api/", "/json/", "/static/", "/health")


def tour_messages(realm_id: int, prefix: str = "") -> Q:
    """Messages from the built-in tour of the product, which chats here never show.

    They explain topics and link to a help site, neither of which this app has.
    """
    from zerver.models.users import get_system_bot

    welcome_bot = get_system_bot(settings.WELCOME_BOT, realm_id)
    notification_bot = get_system_bot(settings.NOTIFICATION_BOT, realm_id)
    return Q(**{f"{prefix}sender_id": welcome_bot.id}) | Q(
        **{
            f"{prefix}sender_id": notification_bot.id,
            f"{prefix}subject__in": ["NIVASKY updates", "Zulip updates"],
        }
    )


def is_allowed(path: str) -> bool:
    if BLOCKED.match(path):
        return False
    return path in ALLOWED_PAGES or path.startswith(ALLOWED_PREFIXES)


class PrivateExceptionReporter(ExceptionReporter):
    """Errors are logged on the server; visitors never see code, settings or chat data."""

    @override
    def get_traceback_html(self) -> str:
        return "<h1>Something went wrong</h1><p>Please go back and try again.</p>"

    @override
    def get_traceback_text(self) -> str:
        return "Something went wrong"


class LockdownMiddleware:
    def __init__(self, get_response: Callable[[HttpRequest], HttpResponseBase]) -> None:
        self.get_response = get_response

    def __call__(self, request: HttpRequest) -> HttpResponseBase:
        if not settings.LOCKDOWN:
            return self.get_response(request)
        response: HttpResponseBase
        host = settings.REALM_HOSTS.get("zulip")
        if (
            host is not None
            and request.method == "GET"
            and request.get_host() != host
            and not request.path_info.startswith(CANONICAL_HOST_EXEMPT)
        ):
            # For example, localhost on the server itself: use the address everyone uses.
            response = HttpResponseRedirect(f"{settings.EXTERNAL_URI_SCHEME}{host}/")
        elif is_allowed(request.path_info):
            response = self.get_response(request)
        elif request.method == "GET" and not request.path_info.startswith(("/json/", "/api/")):
            # "/" shows the app, or the login page when logged out.
            response = HttpResponseRedirect("/")
        else:
            response = HttpResponseNotFound()
        for name, value in SECURITY_HEADERS.items():
            response.headers.setdefault(name, value)
        return response

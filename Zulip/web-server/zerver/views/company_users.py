from django.db import transaction
from django.http import HttpRequest, HttpResponse
from pydantic import Json

from zerver.actions.user_settings import do_change_password, do_regenerate_api_key
from zerver.decorator import require_realm_admin
from zerver.forms import PASSWORD_TOO_WEAK_ERROR
from zerver.lib.exceptions import JsonableError, OrganizationOwnerRequiredError
from zerver.lib.response import json_success
from zerver.lib.sessions import delete_user_sessions
from zerver.lib.typed_endpoint import PathOnly, typed_endpoint
from zerver.lib.users import access_user_by_id
from zerver.models import UserProfile
from zproject.backends import check_password_strength


@require_realm_admin
@typed_endpoint
def reset_user_password(
    request: HttpRequest,
    user_profile: UserProfile,
    *,
    user_id: PathOnly[Json[int]],
    password: str,
) -> HttpResponse:
    """Lets an admin set a new password, and logs that person out everywhere."""
    target = access_user_by_id(user_profile, user_id, allow_bots=False, for_admin=True)
    if target.is_realm_owner and not user_profile.is_realm_owner:
        raise OrganizationOwnerRequiredError
    if not check_password_strength(password):
        raise JsonableError(str(PASSWORD_TOO_WEAK_ERROR))
    with transaction.atomic(durable=True):
        do_change_password(target, password)
        do_regenerate_api_key(target, user_profile)
    delete_user_sessions(target)
    return json_success(request)

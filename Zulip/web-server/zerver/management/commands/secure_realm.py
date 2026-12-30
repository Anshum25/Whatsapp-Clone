from argparse import ArgumentParser
from typing import Any

from typing_extensions import override

from zerver.actions.realm_settings import (
    do_change_realm_permission_group_setting,
    do_set_realm_property,
)
from zerver.lib.management import ZulipBaseCommand
from zerver.models import NamedUserGroup
from zerver.models.groups import SystemGroups

ADMIN_ONLY = [
    "can_create_public_channel_group",
    "can_create_private_channel_group",
    "can_create_web_public_channel_group",
    "can_add_subscribers_group",
    "can_invite_users_group",
    "create_multiuse_invite_group",
    "can_create_groups",
    "can_manage_all_groups",
    "can_create_bots_group",
    "can_create_write_only_bots_group",
    "can_add_custom_emoji_group",
    "can_delete_any_message_group",
    "can_move_messages_between_channels_group",
]


class Command(ZulipBaseCommand):
    help = "Let only administrators create channels, users, groups and bots."

    @override
    def add_arguments(self, parser: ArgumentParser) -> None:
        self.add_realm_args(parser, required=True)
        parser.add_argument("--name", help="New organization name")

    @override
    def handle(self, *args: Any, **options: Any) -> None:
        realm = self.get_realm(options)
        assert realm is not None
        admins = NamedUserGroup.objects.get(
            name=SystemGroups.ADMINISTRATORS, realm_for_sharding=realm, is_system_group=True
        )
        for setting in ADMIN_ONLY:
            if getattr(realm, setting).id != admins.usergroup_ptr_id:
                do_change_realm_permission_group_setting(
                    realm, setting, admins.usergroup_ptr, acting_user=None
                )
        wanted: dict[str, Any] = {
            "invite_required": True,
            "enable_spectator_access": False,
            "digest_emails_enabled": False,
            "send_welcome_emails": False,
        }
        if options["name"]:
            wanted["name"] = options["name"]
            wanted["description"] = f"{options['name']} company chat"
        for name, value in wanted.items():
            if getattr(realm, name) != value:
                do_set_realm_property(realm, name, value, acting_user=None)
        self.stdout.write(f"{realm.name}: only administrators can create channels and users.")

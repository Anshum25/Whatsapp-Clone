from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [
        ("zerver", "0827_alter_realm_can_create_calls_group"),
    ]

    operations = [
        migrations.AddField(
            model_name="stream",
            name="is_broadcast",
            field=models.BooleanField(default=False, db_default=False),
        ),
    ]

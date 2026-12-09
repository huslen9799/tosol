from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("core", "0011_propertycomment_propertycommentlike"),
    ]

    operations = [
        migrations.CreateModel(
            name="NearbySnapshot",
            fields=[
                ("id", models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name="ID")),
                ("latitude", models.FloatField()),
                ("longitude", models.FloatField()),
                ("result", models.JSONField(default=dict)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("property", models.OneToOneField(on_delete=django.db.models.deletion.CASCADE, related_name="nearby_snapshot", to="core.property")),
            ],
        ),
    ]

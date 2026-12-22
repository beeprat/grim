package io.github.beeprat.grim;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.view.View;
import android.widget.RemoteViews;

// Home screen widget: cover, title, artist, previous / play / next. GrimMedia.publish keeps it current. With the app
// closed it shows the last song, and its buttons open the app.
public class GrimWidget extends AppWidgetProvider {
    private static final String ACTION = "io.github.beeprat.grim.WIDGET";

    static void show(Context context, String title, String artist, Bitmap cover, boolean playing) {
        SharedPreferences last = context.getSharedPreferences("widget", Context.MODE_PRIVATE);
        if (!title.equals(last.getString("title", "")) || !artist.equals(last.getString("artist", "")))
            last.edit().putString("title", title).putString("artist", artist).apply();
        AppWidgetManager manager = AppWidgetManager.getInstance(context);
        ComponentName name = new ComponentName(context, GrimWidget.class);
        if (manager == null || manager.getAppWidgetIds(name).length == 0)
            return;
        RemoteViews views = new RemoteViews(context.getPackageName(), id(context, "layout", "widget"));
        views.setTextViewText(id(context, "id", "widget_title"), title.isEmpty() ? "grim." : title);
        views.setTextViewText(id(context, "id", "widget_artist"), artist);
        views.setViewVisibility(id(context, "id", "widget_artist"), artist.isEmpty() ? View.GONE : View.VISIBLE);
        if (cover != null) // small: it is sent to the launcher on every change
            views.setImageViewBitmap(id(context, "id", "widget_cover"), Bitmap.createScaledBitmap(cover, 160,
                Math.max(1, 160 * cover.getHeight() / cover.getWidth()), true));
        else
            views.setImageViewResource(id(context, "id", "widget_cover"), id(context, "drawable", "ic_launcher_foreground"));
        views.setImageViewResource(id(context, "id", "widget_play"),
            playing ? android.R.drawable.ic_media_pause : android.R.drawable.ic_media_play);
        views.setContentDescription(id(context, "id", "widget_play"), playing ? "Pause" : "Play");
        views.setOnClickPendingIntent(id(context, "id", "widget_root"), open(context));
        button(context, views, "widget_previous", GrimMedia.COMMAND_PREVIOUS);
        button(context, views, "widget_play", playing ? GrimMedia.COMMAND_PAUSE : GrimMedia.COMMAND_PLAY);
        button(context, views, "widget_next", GrimMedia.COMMAND_NEXT);
        manager.updateAppWidget(name, views);
    }

    private static void showLast(Context context) {
        SharedPreferences last = context.getSharedPreferences("widget", Context.MODE_PRIVATE);
        show(context, last.getString("title", ""), last.getString("artist", ""), null, false);
    }

    // To this class, not GrimMedia's receiver: that one is gone when Android has ended the app.
    private static void button(Context context, RemoteViews views, String view, int command) {
        views.setOnClickPendingIntent(id(context, "id", view), !GrimMedia.ready() ? open(context)
            : PendingIntent.getBroadcast(context, 100 + command,
                new Intent(context, GrimWidget.class).setAction(ACTION).putExtra("command", command),
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT));
    }

    private static PendingIntent open(Context context) {
        return PendingIntent.getActivity(context, 0,
            context.getPackageManager().getLaunchIntentForPackage(context.getPackageName()), PendingIntent.FLAG_IMMUTABLE);
    }

    private static int id(Context context, String type, String name) {
        return context.getResources().getIdentifier(name, type, context.getPackageName());
    }

    @Override
    public void onUpdate(Context context, AppWidgetManager manager, int[] ids) {
        if (GrimMedia.ready())
            GrimMedia.refreshWidget();
        else
            showLast(context);
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        if (!ACTION.equals(intent.getAction())) {
            super.onReceive(context, intent);
            return;
        }
        if (GrimMedia.ready()) {
            GrimMedia.onCommand(intent.getIntExtra("command", GrimMedia.COMMAND_PLAY));
            return;
        }
        showLast(context); // the app was ended since: from now on the buttons open it
        try {
            open(context).send();
        } catch (Exception ignored) {
            // Android may refuse to open it from here: the next tap does
        }
    }
}

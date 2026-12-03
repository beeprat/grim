package io.github.beeprat.grim;

import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;

// Holds GrimMedia's notification in the foreground while music plays, so Android does not stop the app
// in the background. Paused: the notification stays but can be swiped away, and the app may be stopped.
public class GrimMediaService extends Service {
    private static GrimMediaService running;

    static void begin(Context context) {
        if (running != null)
            running.show();
        else
            context.startForegroundService(new Intent(context, GrimMediaService.class));
    }

    static void pause() {
        if (running != null)
            running.stopForeground(STOP_FOREGROUND_DETACH);
    }

    static void end() {
        if (running != null) {
            running.stopForeground(STOP_FOREGROUND_REMOVE);
            running.stopSelf();
        }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        running = this;
        show();
        return START_NOT_STICKY;
    }

    private void show() {
        if (GrimMedia.notification == null)
            return;
        if (Build.VERSION.SDK_INT >= 29)
            startForeground(GrimMedia.NOTIFICATION_ID, GrimMedia.notification,
                            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK);
        else
            startForeground(GrimMedia.NOTIFICATION_ID, GrimMedia.notification);
    }

    @Override
    public void onDestroy() {
        running = null;
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}

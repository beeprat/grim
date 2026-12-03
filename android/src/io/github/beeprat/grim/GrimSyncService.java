package io.github.beeprat.grim;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;

// Keeps Wi-Fi sync running with the app in the background or the screen off: a foreground service with
// a "Syncing" notification, a partial wake lock and a high-performance Wi-Fi lock, held only while the
// sync runs (WifiSyncController.busy).
public class GrimSyncService extends Service {
    private static final String CHANNEL = "sync";
    private static final int NOTIFICATION_ID = 2;
    private PowerManager.WakeLock wakeLock;
    private WifiManager.WifiLock wifiLock;

    public static void setRunning(Context context, boolean on) {
        Intent intent = new Intent(context, GrimSyncService.class);
        if (on)
            context.startForegroundService(intent);
        else
            context.stopService(intent);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        getSystemService(NotificationManager.class).createNotificationChannel(
            new NotificationChannel(CHANNEL, "Sync", NotificationManager.IMPORTANCE_LOW));
        int icon = getResources().getIdentifier("ic_launcher_foreground", "drawable", getPackageName());
        Intent open = getPackageManager().getLaunchIntentForPackage(getPackageName());
        Notification notification = new Notification.Builder(this, CHANNEL)
            .setSmallIcon(icon != 0 ? icon : android.R.drawable.stat_sys_download)
            .setContentTitle("grim.")
            .setContentText("Syncing with the computer")
            .setOngoing(true)
            .setContentIntent(open == null ? null
                : PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
            .build();
        if (Build.VERSION.SDK_INT >= 29)
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
        else
            startForeground(NOTIFICATION_ID, notification);
        if (wakeLock == null) {
            wakeLock = getSystemService(PowerManager.class).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "grim:sync");
            wakeLock.acquire(6 * 60 * 60 * 1000L); // a stuck sync cannot drain the battery forever
            wifiLock = ((WifiManager) getApplicationContext().getSystemService(Context.WIFI_SERVICE))
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "grim:sync");
            wifiLock.acquire();
        }
        return START_NOT_STICKY;
    }

    @Override
    public void onDestroy() {
        if (wakeLock != null && wakeLock.isHeld())
            wakeLock.release();
        if (wifiLock != null && wifiLock.isHeld())
            wifiLock.release();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}

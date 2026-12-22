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
import android.net.ConnectivityManager;
import android.net.NetworkCapabilities;
import android.os.BatteryManager;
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

    private static GrimSyncService running;

    public static void setRunning(Context context, boolean on) {
        Intent intent = new Intent(context, GrimSyncService.class);
        try {
            if (on)
                context.startForegroundService(intent);
            else
                context.stopService(intent);
        } catch (RuntimeException e) {
            // Android 12+ refuses a foreground service started from the background (an auto-sync while the
            // app is hidden): the sync still runs while the app lives, just without the notification.
        }
    }

    // "312 / 1076 songs" and a progress bar in the notification.
    public static void progress(Context context, int done, int total) {
        if (running != null)
            context.getSystemService(NotificationManager.class)
                .notify(NOTIFICATION_ID, running.build(done + " / " + total, done, total));
    }

    // After an auto-sync that brought songs: "12 new songs", tapping opens the app.
    public static void songsAdded(Context context, int count) {
        tell(context, NOTIFICATION_ID + 1, count == 1 ? "1 new song" : count + " new songs", "Synced from the computer");
    }

    // An auto-sync found songs the computer no longer has, and left them for the user to check.
    public static void deletesWaiting(Context context, int count) {
        tell(context, NOTIFICATION_ID + 2, count == 1 ? "1 song to delete" : count + " songs to delete",
             "No longer on the computer. More \u2192 Sync \u2192 Prepare shows them.");
    }

    private static void tell(Context context, int id, String title, String text) {
        NotificationManager manager = context.getSystemService(NotificationManager.class);
        manager.createNotificationChannel(new NotificationChannel(CHANNEL, "Sync", NotificationManager.IMPORTANCE_LOW));
        int icon = context.getResources().getIdentifier("ic_launcher_foreground", "drawable", context.getPackageName());
        Intent open = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
        manager.notify(id, new Notification.Builder(context, CHANNEL)
            .setSmallIcon(icon != 0 ? icon : android.R.drawable.stat_sys_download_done)
            .setContentTitle(title)
            .setContentText(text)
            .setAutoCancel(true)
            .setContentIntent(open == null ? null
                : PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE))
            .build());
    }

    // Auto-sync: only while charging and on Wi-Fi.
    public static boolean canAutoSync(Context context) {
        BatteryManager battery = context.getSystemService(BatteryManager.class);
        ConnectivityManager connectivity = context.getSystemService(ConnectivityManager.class);
        NetworkCapabilities network = connectivity.getNetworkCapabilities(connectivity.getActiveNetwork());
        return battery != null && battery.isCharging() && network != null
            && network.hasTransport(NetworkCapabilities.TRANSPORT_WIFI);
    }

    private Notification build(String text, int done, int total) {
        int icon = getResources().getIdentifier("ic_launcher_foreground", "drawable", getPackageName());
        Intent open = getPackageManager().getLaunchIntentForPackage(getPackageName());
        return new Notification.Builder(this, CHANNEL)
            .setSmallIcon(icon != 0 ? icon : android.R.drawable.stat_sys_download)
            .setContentTitle("Syncing with the computer")
            .setContentText(text)
            .setProgress(total, done, total == 0)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open == null ? null
                : PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
            .build();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        getSystemService(NotificationManager.class).createNotificationChannel(
            new NotificationChannel(CHANNEL, "Sync", NotificationManager.IMPORTANCE_LOW));
        running = this;
        Notification notification = build("grim.", 0, 0);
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
        running = null;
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

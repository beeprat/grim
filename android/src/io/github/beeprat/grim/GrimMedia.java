package io.github.beeprat.grim;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.app.Activity;
import android.content.pm.PackageManager;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.drawable.Icon;
import android.media.MediaMetadata;
import android.media.MediaMetadataRetriever;
import android.media.MediaScannerConnection;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;

import java.io.File;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

// The playing song in Android's notification shade, lock screen and media controls: a MediaSession plus a
// MediaStyle notification. AndroidMediaSession (C++) calls update()/stop(); buttons, headset keys and the
// system controls come back through the native onCommand()/onSeek(). Everything runs on the main looper.
public class GrimMedia {
    static final int COMMAND_PLAY = 0, COMMAND_PAUSE = 1, COMMAND_NEXT = 2, COMMAND_PREVIOUS = 3,
                     COMMAND_SHUFFLE = 4, COMMAND_REPEAT = 5;
    static final int NOTIFICATION_ID = 1;
    private static final String CHANNEL = "playback";
    private static final String ACTION = "io.github.beeprat.grim.MEDIA";

    static boolean ready() { return app != null; } // C++ is up and takes commands

    static native void onCommand(int command);
    static native void onSeek(long positionMs);

    private static final Handler main = new Handler(Looper.getMainLooper());
    private static Context app;
    private static MediaSession session;
    private static boolean playing, shuffle;
    private static int repeat; // PlayerController::Repeat: 0 off, 1 all, 2 one
    private static String title = "", artist = "", album = "", path = "";
    private static long durationMs;
    private static Bitmap cover;
    private static String coverPath = "";
    static Notification notification; // the latest one, for GrimMediaService.startForeground

    public static void update(Context context, String songTitle, String songArtist, String songAlbum, String songPath,
                              boolean isPlaying, long duration, long position,
                              boolean isShuffle, int repeatMode) {
        main.post(() -> {
            setUp(context);
            title = songTitle;
            artist = songArtist;
            album = songAlbum;
            path = songPath;
            if (isPlaying && !playing && focus != null)
                app.getSystemService(AudioManager.class).requestAudioFocus(focus);
            playing = isPlaying;
            shuffle = isShuffle;
            repeat = repeatMode;
            durationMs = duration;
            if (!path.equals(coverPath))
                loadCover(path);
            publish(position);
        });
    }

    // Back on the main page: hide the app like Home does, instead of quitting (and stopping the music).
    // Files copied in by USB or a file manager can wait long for Android's media index, and until then the
    // audio permission hides them from grim. Asks for the folders (each scanned with everything under it) and
    // waits, at most 30 s. Called from the library scan's worker thread, never the main one.
    public static void indexFolders(Context context, String[] folders) {
        CountDownLatch done = new CountDownLatch(folders.length);
        MediaScannerConnection.scanFile(context, folders, null, (path, uri) -> done.countDown());
        try {
            done.await(30, TimeUnit.SECONDS);
        } catch (InterruptedException ignored) {
        }
    }

    // Files grim did not make can only be deleted or changed through Android's own "Allow grim to ...?" prompt
    // (Android 11+). Finds them in the media index and shows the prompt; false if it can't (older Android,
    // none indexed).
    public static boolean requestAccess(Context context, String[] paths, boolean delete) {
        if (Build.VERSION.SDK_INT < 30 || !(context instanceof Activity))
            return false;
        android.net.Uri table = android.provider.MediaStore.Audio.Media.getContentUri("external");
        java.util.ArrayList<android.net.Uri> items = new java.util.ArrayList<>();
        try {
            for (String path : paths) {
                try (android.database.Cursor cursor = context.getContentResolver().query(table,
                        new String[] { android.provider.MediaStore.MediaColumns._ID },
                        android.provider.MediaStore.MediaColumns.DATA + "=?", new String[] { path }, null)) {
                    if (cursor != null && cursor.moveToFirst())
                        items.add(android.content.ContentUris.withAppendedId(table, cursor.getLong(0)));
                }
            }
            if (items.isEmpty())
                return false;
            android.app.PendingIntent ask = delete
                    ? android.provider.MediaStore.createDeleteRequest(context.getContentResolver(), items)
                    : android.provider.MediaStore.createWriteRequest(context.getContentResolver(), items);
            ((Activity) context).startIntentSenderForResult(ask.getIntentSender(), 0, null, 0, 0, 0);
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    static void refreshWidget() {
        main.post(() -> GrimWidget.show(app, title, artist, cover, playing));
    }

    public static void toBackground(Context context) {
        if (context instanceof Activity)
            main.post(() -> ((Activity) context).moveTaskToBack(true));
    }

    public static void stop(Context context) {
        main.post(() -> {
            if (app == null)
                return;
            GrimMediaService.end();
            app.getSystemService(NotificationManager.class).cancel(NOTIFICATION_ID);
            session.setActive(false);
            GrimWidget.show(app, "", "", null, false);
        });
    }

    private static AudioFocusRequest focus;
    private static boolean pausedByFocus; // a call or another app paused us: resume when it is done

    private static String audioPermission() {
        return Build.VERSION.SDK_INT >= 33 ? "android.permission.READ_MEDIA_AUDIO"
                                           : "android.permission.READ_EXTERNAL_STORAGE";
    }

    // Read by main.cpp when the app comes back: a newly granted permission needs a rescan.
    public static boolean hasAudioPermission(Context context) {
        return context.checkSelfPermission(audioPermission()) == PackageManager.PERMISSION_GRANTED;
    }

    // Battery % of a connected Bluetooth audio device, plus 1000 when it is earbuds, or -1 (none, unknown, or no
    // permission). Asks for the
    // permission once. shortcut: getBatteryLevel/isConnected are hidden APIs read by reflection; some phones or
    // headphones never report a level, use BluetoothHeadset's vendor events if that matters.
    private static boolean askedBluetooth;
    public static int headphoneBattery(Context context) {
        if (Build.VERSION.SDK_INT >= 31
            && context.checkSelfPermission("android.permission.BLUETOOTH_CONNECT") != PackageManager.PERMISSION_GRANTED) {
            if (!askedBluetooth && context instanceof Activity) {
                askedBluetooth = true;
                ((Activity) context).requestPermissions(new String[] { "android.permission.BLUETOOTH_CONNECT" }, 2);
            }
            return -1;
        }
        try {
            android.bluetooth.BluetoothManager manager = context.getSystemService(android.bluetooth.BluetoothManager.class);
            if (manager == null || manager.getAdapter() == null)
                return -1;
            for (android.bluetooth.BluetoothDevice device : manager.getAdapter().getBondedDevices()) {
                if (!(Boolean) device.getClass().getMethod("isConnected").invoke(device))
                    continue;
                int level = (Integer) device.getClass().getMethod("getBatteryLevel").invoke(device);
                if (level >= 0)
                    return isEarbuds(device) ? 1000 + level : level;
            }
        } catch (Exception e) {
            // hidden API gone or Bluetooth off: no level
        }
        return -1;
    }

    // Android's output switcher (where the sound plays), else the Bluetooth settings.
    public static void openOutputPicker(Context context) {
        Intent panel = new Intent("com.android.settings.panel.action.MEDIA_OUTPUT")
            .putExtra("com.android.settings.panel.extra.PACKAGE_NAME", context.getPackageName());
        Intent bluetooth = new Intent(android.provider.Settings.ACTION_BLUETOOTH_SETTINGS);
        for (Intent intent : new Intent[] { panel, bluetooth }) {
            if (!(context instanceof Activity))
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            try {
                context.startActivity(intent);
                return;
            } catch (Exception e) {
                // not on this phone: try the next
            }
        }
    }

    // Earbuds: the device says "Untethered Headset" (hidden metadata key 17, set by Fast Pair and similar), else
    // the name gives it away (Buds, AirPods, ...).
    private static boolean isEarbuds(android.bluetooth.BluetoothDevice device) {
        try {
            byte[] type = (byte[]) device.getClass().getMethod("getMetadata", int.class).invoke(device, 17);
            if (type != null)
                return new String(type).equals("Untethered Headset");
        } catch (Exception e) {
            // no metadata API: fall back to the name
        }
        String name = device.getName() == null ? "" : device.getName().toLowerCase();
        return name.contains("bud") || name.contains("pods") || name.contains("tws") || name.contains("earfun");
    }

    private static void setUp(Context context) {
        if (app != null)
            return;
        app = context.getApplicationContext();
        // Music the app did not write itself (copied by USB, another app) stays invisible without the audio
        // permission. Android 13+: without the notification one the playback notification may be hidden.
        java.util.List<String> wanted = new java.util.ArrayList<>();
        if (!hasAudioPermission(context))
            wanted.add(audioPermission());
        if (Build.VERSION.SDK_INT >= 33
            && context.checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED)
            wanted.add("android.permission.POST_NOTIFICATIONS");
        if (!wanted.isEmpty() && context instanceof Activity)
            ((Activity) context).requestPermissions(wanted.toArray(new String[0]), 1);

        // Headphones unplugged / Bluetooth gone: pause instead of playing out loud.
        BroadcastReceiver noisy = new BroadcastReceiver() {
            @Override public void onReceive(Context c, Intent intent) { onCommand(COMMAND_PAUSE); }
        };
        app.registerReceiver(noisy, new IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY));

        // Calls and other players: pause while they have the audio, resume after a short interruption.
        focus = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(new AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
            .setOnAudioFocusChangeListener(change -> {
                if (change == AudioManager.AUDIOFOCUS_LOSS) {
                    pausedByFocus = false;
                    onCommand(COMMAND_PAUSE);
                } else if (change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT
                           || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK) {
                    if (playing) {
                        pausedByFocus = true;
                        onCommand(COMMAND_PAUSE);
                    }
                } else if (change == AudioManager.AUDIOFOCUS_GAIN && pausedByFocus) {
                    pausedByFocus = false;
                    onCommand(COMMAND_PLAY);
                }
            }, main)
            .build();
        app.getSystemService(NotificationManager.class).createNotificationChannel(
            new NotificationChannel(CHANNEL, "Playback", NotificationManager.IMPORTANCE_LOW));

        session = new MediaSession(app, "grim");
        session.setCallback(new MediaSession.Callback() {
            @Override public void onPlay() { GrimMedia.onCommand(COMMAND_PLAY); }
            @Override public void onPause() { GrimMedia.onCommand(COMMAND_PAUSE); }
            @Override public void onStop() { GrimMedia.onCommand(COMMAND_PAUSE); }
            @Override public void onSkipToNext() { GrimMedia.onCommand(COMMAND_NEXT); }
            @Override public void onSkipToPrevious() { GrimMedia.onCommand(COMMAND_PREVIOUS); }
            @Override public void onSeekTo(long position) { GrimMedia.onSeek(position); }
            @Override public void onCustomAction(String action, android.os.Bundle extras) {
                GrimMedia.onCommand(action.equals("shuffle") ? COMMAND_SHUFFLE : COMMAND_REPEAT);
            }
        });

        // The notification's buttons send this broadcast to the app only.
        BroadcastReceiver receiver = new BroadcastReceiver() {
            @Override public void onReceive(Context c, Intent intent) {
                onCommand(intent.getIntExtra("command", COMMAND_PLAY));
            }
        };
        IntentFilter filter = new IntentFilter(ACTION);
        if (Build.VERSION.SDK_INT >= 33)
            app.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED);
        else
            app.registerReceiver(receiver, filter);
    }

    // The song's own picture, else cover.jpg / folder.jpg next to it; decoded off the main thread.
    private static void loadCover(String songPath) {
        coverPath = songPath;
        cover = null;
        new Thread(() -> {
            Bitmap found = null;
            try {
                MediaMetadataRetriever retriever = new MediaMetadataRetriever();
                retriever.setDataSource(songPath);
                byte[] picture = retriever.getEmbeddedPicture();
                retriever.release();
                if (picture != null)
                    found = decode(picture, null);
            } catch (Exception ignored) {
            }
            File folder = new File(songPath).getParentFile();
            for (String name : new String[] {"cover.jpg", "folder.jpg", "cover.png", "front.jpg"}) {
                if (found != null || folder == null)
                    break;
                File file = new File(folder, name);
                if (file.isFile())
                    found = decode(null, file.getPath());
            }
            final Bitmap result = found;
            main.post(() -> {
                if (!songPath.equals(coverPath))
                    return; // the song changed meanwhile
                cover = result;
                publish(-1);
            });
        }).start();
    }

    private static Bitmap decode(byte[] bytes, String file) {
        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        if (bytes != null) BitmapFactory.decodeByteArray(bytes, 0, bytes.length, bounds);
        else BitmapFactory.decodeFile(file, bounds);
        BitmapFactory.Options options = new BitmapFactory.Options();
        options.inSampleSize = 1;
        while (Math.max(bounds.outWidth, bounds.outHeight) / (options.inSampleSize * 2) >= 512)
            options.inSampleSize *= 2; // about 512 px is plenty for the shade and lock screen
        return bytes != null ? BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options)
                             : BitmapFactory.decodeFile(file, options);
    }

    private static long lastPosition;

    // position < 0: keep the last one (a cover arrived).
    private static void publish(long position) {
        if (position >= 0)
            lastPosition = position;
        MediaMetadata.Builder metadata = new MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
            .putString(MediaMetadata.METADATA_KEY_ALBUM, album)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, durationMs);
        if (cover != null)
            metadata.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, cover);
        session.setMetadata(metadata.build());
        int shuffleIcon = drawable(shuffle ? "ic_shuffle_on" : "ic_shuffle_off");
        int repeatIcon = drawable(repeat == 2 ? "ic_repeat_one" : repeat == 1 ? "ic_repeat_on" : "ic_repeat_off");
        // Custom actions: Android 13+ builds its media controls from the session, not the notification's buttons.
        session.setPlaybackState(new PlaybackState.Builder()
            .addCustomAction("shuffle", "Shuffle", shuffleIcon)
            .addCustomAction("repeat", "Repeat", repeatIcon)
            .setActions(PlaybackState.ACTION_PLAY | PlaybackState.ACTION_PAUSE | PlaybackState.ACTION_PLAY_PAUSE
                        | PlaybackState.ACTION_SKIP_TO_NEXT | PlaybackState.ACTION_SKIP_TO_PREVIOUS
                        | PlaybackState.ACTION_SEEK_TO)
            .setState(playing ? PlaybackState.STATE_PLAYING : PlaybackState.STATE_PAUSED, lastPosition,
                      playing ? 1f : 0f)
            .build());
        session.setActive(true);

        Intent launch = app.getPackageManager().getLaunchIntentForPackage(app.getPackageName());
        int icon = app.getResources().getIdentifier("ic_launcher_foreground", "drawable", app.getPackageName());
        notification = new Notification.Builder(app, CHANNEL)
            .setSmallIcon(icon != 0 ? icon : android.R.drawable.ic_media_play)
            .setContentTitle(title)
            .setContentText(artist)
            .setLargeIcon(cover)
            .setContentIntent(PendingIntent.getActivity(app, 0, launch, PendingIntent.FLAG_IMMUTABLE))
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(playing)
            .setShowWhen(false)
            .addAction(button(shuffleIcon, "Shuffle", COMMAND_SHUFFLE))
            .addAction(button(android.R.drawable.ic_media_previous, "Previous", COMMAND_PREVIOUS))
            .addAction(playing ? button(android.R.drawable.ic_media_pause, "Pause", COMMAND_PAUSE)
                               : button(android.R.drawable.ic_media_play, "Play", COMMAND_PLAY))
            .addAction(button(android.R.drawable.ic_media_next, "Next", COMMAND_NEXT))
            .addAction(button(repeatIcon, "Repeat", COMMAND_REPEAT))
            .setStyle(new Notification.MediaStyle()
                          .setMediaSession(session.getSessionToken())
                          .setShowActionsInCompactView(1, 2, 3))
            .build();

        // Playing: a foreground service, so Android keeps the app (and the music) alive in the background.
        if (playing)
            GrimMediaService.begin(app);
        else
            GrimMediaService.pause();
        app.getSystemService(NotificationManager.class).notify(NOTIFICATION_ID, notification);
        GrimWidget.show(app, title, artist, cover, playing);
    }

    private static int drawable(String name) {
        return app.getResources().getIdentifier(name, "drawable", app.getPackageName());
    }

    private static Notification.Action button(int icon, String name, int command) {
        Intent intent = new Intent(ACTION).setPackage(app.getPackageName()).putExtra("command", command);
        PendingIntent pending = PendingIntent.getBroadcast(app, command, intent,
            PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        return new Notification.Action.Builder(Icon.createWithResource(app, icon), name, pending).build();
    }
}

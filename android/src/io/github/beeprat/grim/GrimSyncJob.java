package io.github.beeprat.grim;

import android.app.ActivityManager;
import android.app.Service;
import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Process;

import org.qtproject.qt.android.bindings.QtService;

// Auto-sync with the app closed: about once an hour, while charging and on Wi-Fi, Android starts this in a process
// of its own (":sync"), and Runner there runs main() with "-sync" (syncOnly() in main.cpp), without a window.
// With the app open or in the background its own timer does the sync; this only wakes it, as Android may have
// frozen it. Opening the app ends the process (appStarted), so the two never use the databases together.
// shortcut: Android stops a job after 10 minutes; a longer sync goes on from there the next hour.
public class GrimSyncJob extends JobService {
    private static final int JOB_ID = 1;
    private static final long WAKE_MS = 9 * 60 * 1000L;
    private static GrimSyncJob running;

    private JobParameters params;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final ServiceConnection connection = new ServiceConnection() {
        @Override
        public void onServiceConnected(ComponentName name, IBinder binder) {}

        @Override
        public void onServiceDisconnected(ComponentName name) {}
    };

    // The sync itself: Qt in the ":sync" process. Destroying it ends that process.
    public static class Runner extends QtService {}

    // In the app's process: being bound thaws it.
    public static class Wake extends Service {
        @Override
        public IBinder onBind(Intent intent) {
            return null;
        }
    }

    public static void schedule(Context context, boolean on) {
        JobScheduler scheduler = context.getSystemService(JobScheduler.class);
        if (!on)
            scheduler.cancel(JOB_ID);
        else if (scheduler.getPendingJob(JOB_ID) == null) // scheduling again would start its hour anew
            scheduler.schedule(new JobInfo.Builder(JOB_ID, new ComponentName(context, GrimSyncJob.class))
                .setPeriodic(60 * 60 * 1000L)
                .setRequiresCharging(true)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED)
                .setPersisted(true)
                .build());
    }

    // The app opens: it takes over from a sync running without it.
    public static void appStarted(Context context) {
        int pid = find(context, context.getPackageName() + ":sync");
        if (pid != 0)
            Process.killProcess(pid);
    }

    // Called by syncOnly() at its end.
    public static void finished() {
        GrimSyncJob job = running;
        if (job != null)
            job.handler.post(job::finish);
    }

    private static int find(Context context, String process) {
        for (ActivityManager.RunningAppProcessInfo info
                : context.getSystemService(ActivityManager.class).getRunningAppProcesses())
            if (info.processName.equals(process))
                return info.pid;
        return 0;
    }

    private void finish() {
        if (params == null)
            return;
        jobFinished(params, false);
        params = null;
        unbindService(connection);
    }

    @Override
    public boolean onStartJob(JobParameters parameters) {
        running = this;
        params = parameters;
        boolean appAlive = find(this, getPackageName()) != 0;
        bindService(new Intent(this, appAlive ? Wake.class : Runner.class), connection, Context.BIND_AUTO_CREATE);
        if (appAlive)
            handler.postDelayed(this::finish, WAKE_MS);
        return true;
    }

    @Override
    public boolean onStopJob(JobParameters parameters) { // unplugged, Wi-Fi gone or out of time
        if (params != null) {
            params = null;
            unbindService(connection);
        }
        return false; // the next hour goes on
    }
}

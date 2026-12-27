# CI asks again for the Mac jobs GitHub drops (2026-12-27)

When GitHub has no free Mac for a job, it ends the job after 15 minutes to three and a half hours, and the run fails although nothing in the change did.
In the 27 days from 2026-11-30 it dropped 72 jobs.
31 of 133 pull request runs had one, and in all 31 nothing else had failed.
Most were asked for again within two minutes by whoever watched the run, but two waited nine and ten hours, and on `main` nine of ten were never asked for again.

- **What happens now.** `.github/workflows/ask-again-for-macs.yml` looks when a run of `CI` or `Kept simulators` fails, and every 15 minutes, and asks GitHub again for the dropped jobs.
  It runs on Linux and takes about 20 seconds.
- **Which runs qualify.** Only a run where a dropped job is all that is wrong, so a failed test still waits for its fix.
  A pull request's run counts only while it is open and the run is for its current version; on `main`, only the newest run of each workflow counts.
- **When it gives up.** After the sixth try.
  The longest shortage seen dropped one job four times in a row.
- **How a dropped job is told apart.** GitHub reports it as cancelled, with no runner and no steps.
  A job stopped at its time limit is cancelled too, but it has both.

The schedule is there because GitHub's documentation does not say that a run which a workflow asked for again is announced when it ends.

With the same runs and one minute from a failed run to asking again, the 26 pull request runs that had a dropped job and later passed would have taken a median 116 minutes instead of 138.
All 30 runs that somebody asked for again would have waited 25 hours less, nearly all of it in the few that nobody was watching.

Before it was merged, a trial on a temporary branch asked for the dropped jobs of `main`'s two newest runs, and a second look right after found nothing left to ask for.

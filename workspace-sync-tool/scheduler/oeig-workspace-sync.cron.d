# /etc/cron.d/oeig-workspace-sync - Debian/Ubuntu cron only.
# NixOS cron ignores /etc/cron.d entirely: use the per-user crontab or the
# systemd timer there. See the workspace-sync-tool skill, "Schedule It".
#
# One line per user whose ~/code/oeig should sync; [USER] is the login name.
# Cron sets HOME to that user's home, and the test skips users with no workspace.
SHELL=/bin/sh
0 7 * * * [USER] f="$HOME/code/oeig/repo-utils/workspace-sync-tool/scripts/workspace-sync.sh"; [ -x "$f" ] && "$f" >/dev/null 2>&1

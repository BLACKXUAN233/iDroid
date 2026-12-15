// SPDX-License-Identifier: GPL-3.0-or-later

// Injection probe for the Apple Account work: fwprep (tools/fwprep/launchd.go) puts this
// library into DYLD_INSERT_LIBRARIES of com.apple.syslogd (starts at boot) and
// com.apple.akd (starts on demand) while it is installed in /usr/libexec. Its constructor
// appends one line for each load, so the file says whether dyld accepted the variable for
// iDroid's platform daemons. Remove the entries from fwprep and this library when the
// check is done (guest/probe is not a shipped feature).

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

__attribute__((constructor))
static void idroid_probe(void) {
  char path[256];
  const char* name = getprogname();
  if (!name || !*name) name = "unknown";
  // One file per process: a daemon may not run as the user that wrote another daemon's.
  snprintf(path, sizeof path, "/private/var/tmp/idroid-inject-probe-%s.txt", name);
  int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
  if (fd < 0) return;
  time_t now = time(NULL);
  struct tm t;
  gmtime_r(&now, &t);
  char line[256];
  int n = snprintf(line, sizeof line, "%04d-%02d-%02dT%02d:%02d:%02dZ uid=%u euid=%u pid=%d\n",
                   t.tm_year + 1900, t.tm_mon + 1, t.tm_mday, t.tm_hour, t.tm_min, t.tm_sec,
                   (unsigned)getuid(), (unsigned)geteuid(), (int)getpid());
  if (n > 0) {
    if (n > (int)sizeof line - 1) n = (int)sizeof line - 1;
    if (write(fd, line, (size_t)n) < 0) {
      // Nothing to add; the caller reads the file only when a line was written.
    }
  }
  close(fd);
}

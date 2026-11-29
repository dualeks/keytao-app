#include "my_application.h"

int main(int argc, char** argv) {
  // CLI callers wait for their own exit status, even when the GUI is running.
  gboolean command = FALSE;
  for (int i = 1; i < argc; ++i) {
    if (g_str_equal(argv[i], "--deploy") || g_str_equal(argv[i], "--reload") ||
        g_str_equal(argv[i], "--disable-engine") || g_str_equal(argv[i], "--enable-engine")) {
      command = TRUE;
    }
  }
  g_autoptr(MyApplication) app = my_application_new(command);
  return g_application_run(G_APPLICATION(app), argc, argv);
}

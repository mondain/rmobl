// Stands a pseudo-terminal in for a radio, and a made-up sysfs for USB.
#include <fcntl.h>
#include <poll.h>
#include <sys/stat.h>
#include <termios.h>
#include <unistd.h>

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <future>
#include <mutex>
#include <string>
#include <thread>

#include "serial_port.h"

#define CHECK(condition)                                           \
  do {                                                             \
    if (!(condition)) {                                            \
      std::fprintf(stderr, "line %d: %s\n", __LINE__, #condition); \
      std::exit(1);                                                \
    }                                                              \
  } while (0)

using namespace std::chrono_literals;

static void Run(const std::string& command) {
  CHECK(std::system(command.c_str()) == 0);
}

static void TestList() {
  char root_template[] = "/tmp/rmobl-serial-XXXXXX";
  const std::string root = mkdtemp(root_template);
  const std::string sys = root + "/sys";
  // A CDC device, a bridge chip one level deeper with no product name, and a
  // port that is not USB.
  Run("mkdir -p " + sys + "/class/tty/ttyACM1 " + sys + "/class/tty/ttyUSB0 " +
      sys + "/class/tty/ttyS0 " + sys + "/usb/1-1/1-1:1.0 " + sys +
      "/usb/1-2/1-2:1.0/ttyUSB0 " + sys + "/pnp/00:01");
  Run("echo 239a > " + sys + "/usb/1-1/idVendor && echo 8029 > " + sys +
      "/usb/1-1/idProduct && echo 'LilyGo T-Echo' > " + sys +
      "/usb/1-1/product");
  Run("echo 10c4 > " + sys + "/usb/1-2/idVendor && echo ea60 > " + sys +
      "/usb/1-2/idProduct");
  Run("ln -s " + sys + "/usb/1-1/1-1:1.0 " + sys + "/class/tty/ttyACM1/device");
  Run("ln -s " + sys + "/usb/1-2/1-2:1.0/ttyUSB0 " + sys +
      "/class/tty/ttyUSB0/device");
  Run("ln -s " + sys + "/pnp/00:01 " + sys + "/class/tty/ttyS0/device");

  const auto devices = SerialPort::List(sys, "/dev");
  CHECK(devices.size() == 2);
  CHECK(devices[0].name == "LilyGo T-Echo");
  CHECK(devices[0].path == "/dev/ttyACM1");
  CHECK(devices[1].name == "USB 10c4:ea60");
  CHECK(devices[1].path == "/dev/ttyUSB0");
  CHECK(devices[0].id != devices[1].id);
  Run("rm -rf " + root);
}

static int MakeRadio(std::string* path) {
  const int radio = posix_openpt(O_RDWR | O_NOCTTY);
  CHECK(radio >= 0 && grantpt(radio) == 0 && unlockpt(radio) == 0);
  *path = ptsname(radio);
  return radio;
}

static SerialPort::Bytes ReadRadio(int radio, size_t size) {
  SerialPort::Bytes got;
  while (got.size() < size) {
    pollfd waiting = {radio, POLLIN, 0};
    CHECK(poll(&waiting, 1, 2000) == 1);
    uint8_t buffer[4096];
    const ssize_t count = read(radio, buffer, sizeof(buffer));
    CHECK(count > 0);
    got.insert(got.end(), buffer, buffer + count);
  }
  return got;
}

int main() {
  TestList();

  std::string path;
  const int radio = MakeRadio(&path);
  SerialPort port;
  CHECK(port.Open("/dev/rmobl-no-such-device") == SerialPort::Opened::kGone);
  CHECK(!port.IsOpen());
  CHECK(port.Open(path) == SerialPort::Opened::kOk);
  CHECK(port.IsOpen());

  // Another user of the device is turned away.
  SerialPort other;
  CHECK(other.Open(path) == SerialPort::Opened::kBusy);

  std::mutex lock;
  SerialPort::Bytes heard;
  std::promise<void> lost;
  port.StartReading(
      [&](SerialPort::Bytes bytes) {
        std::lock_guard<std::mutex> guard(lock);
        heard.insert(heard.end(), bytes.begin(), bytes.end());
      },
      [&] { lost.set_value(); });

  // Every byte value passes both ways unchanged.
  SerialPort::Bytes all(256);
  for (int i = 0; i < 256; i++) all[i] = i;
  std::promise<bool> written;
  port.Write(all, [&](bool ok) { written.set_value(ok); });
  CHECK(written.get_future().get());
  CHECK(ReadRadio(radio, all.size()) == all);
  CHECK(write(radio, all.data(), all.size()) == 256);
  std::this_thread::sleep_for(200ms);
  {
    std::lock_guard<std::mutex> guard(lock);
    CHECK(heard == all);
  }

  // Closing sends what was written first.
  std::atomic<bool> sent{false};
  port.Write({1, 2, 3}, [&](bool ok) { sent = ok; });
  port.Close();
  CHECK(sent && !port.IsOpen());
  CHECK(ReadRadio(radio, 3) == SerialPort::Bytes({1, 2, 3}));
  std::atomic<int> refused{-1};
  port.Write({4}, [&](bool ok) { refused = ok; });
  CHECK(refused == 0);

  // Unplugging is reported.
  CHECK(port.Open(path) == SerialPort::Opened::kOk);
  std::promise<void> unplugged;
  port.StartReading([](SerialPort::Bytes) {}, [&] { unplugged.set_value(); });
  close(radio);
  CHECK(unplugged.get_future().wait_for(2s) == std::future_status::ready);
  port.Close();
  std::puts("serial_port_test passed");
  return 0;
}

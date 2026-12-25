#include "serial_port.h"

#include <dirent.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/file.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <climits>
#include <condition_variable>
#include <cstdlib>
#include <deque>
#include <fstream>
#include <mutex>
#include <thread>

namespace {

constexpr int kWriteTimeoutMs = 2000;

std::string FirstLine(const std::string& path) {
  std::ifstream file(path);
  std::string line;
  std::getline(file, line);
  return line;
}

// The USB device a tty belongs to is the nearest ancestor with a vendor id.
std::string UsbName(const std::string& tty_device) {
  char resolved[PATH_MAX];
  if (!realpath(tty_device.c_str(), resolved)) return "";
  std::string directory = resolved;
  while (directory.size() > 1) {
    const std::string vendor = FirstLine(directory + "/idVendor");
    if (!vendor.empty()) {
      const std::string product = FirstLine(directory + "/product");
      return !product.empty() ? product
                              : "USB " + vendor + ":" +
                                    FirstLine(directory + "/idProduct");
    }
    directory.erase(directory.find_last_of('/'));
  }
  return "";
}

bool WriteAll(int fd, const SerialPort::Bytes& bytes) {
  const auto deadline = std::chrono::steady_clock::now() +
                        std::chrono::milliseconds(kWriteTimeoutMs);
  size_t done = 0;
  while (done < bytes.size()) {
    const ssize_t count = write(fd, bytes.data() + done, bytes.size() - done);
    if (count >= 0) {
      done += count;
      continue;
    }
    if (errno != EAGAIN && errno != EINTR) return false;
    const auto left = std::chrono::duration_cast<std::chrono::milliseconds>(
        deadline - std::chrono::steady_clock::now());
    if (left.count() <= 0) return false;
    pollfd waiting = {fd, POLLOUT, 0};
    poll(&waiting, 1, static_cast<int>(left.count()));
  }
  return true;
}

}  // namespace

struct SerialPort::Impl {
  struct Write {
    Bytes bytes;
    std::function<void(bool)> done;
  };

  int fd = -1;
  int wake[2] = {-1, -1};  // Ends the reader's wait.
  std::thread reader;
  std::thread writer;
  std::mutex lock;
  std::condition_variable changed;
  // Guarded by lock.
  std::deque<Write> writes;
  bool closing = false;

  void WriteQueued() {
    std::unique_lock<std::mutex> guard(lock);
    while (true) {
      changed.wait(guard, [this] { return closing || !writes.empty(); });
      if (writes.empty()) return;
      Write next = std::move(writes.front());
      writes.pop_front();
      guard.unlock();
      next.done(WriteAll(fd, next.bytes));
      guard.lock();
    }
  }
};

std::vector<SerialPort::Device> SerialPort::List(const std::string& sys,
                                                 const std::string& dev) {
  std::vector<Device> devices;
  const std::string ttys = sys + "/class/tty";
  DIR* directory = opendir(ttys.c_str());
  if (!directory) return devices;
  while (const dirent* entry = readdir(directory)) {
    const std::string tty = entry->d_name;
    const bool cdc = tty.compare(0, 6, "ttyACM") == 0;
    if (!cdc && tty.compare(0, 6, "ttyUSB") != 0) continue;
    const std::string name = UsbName(ttys + "/" + tty + "/device");
    if (name.empty()) continue;
    const int id = (cdc ? 1000 : 2000) + std::atoi(tty.c_str() + 6);
    devices.push_back({id, name, dev + "/" + tty});
  }
  closedir(directory);
  std::sort(devices.begin(), devices.end(),
            [](const Device& a, const Device& b) { return a.id < b.id; });
  return devices;
}

SerialPort::SerialPort() : impl_(std::make_unique<Impl>()) {}

SerialPort::~SerialPort() { Close(); }

SerialPort::Opened SerialPort::Open(const std::string& path) {
  Close();
  const int fd = open(path.c_str(), O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
  if (fd < 0) {
    if (errno == ENOENT || errno == ENODEV || errno == ENXIO) {
      return Opened::kGone;
    }
    if (errno == EACCES || errno == EPERM) return Opened::kAccess;
    return errno == EBUSY ? Opened::kBusy : Opened::kFailed;
  }
  // Two readers would each get a part of what the radio says.
  if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
    close(fd);
    return Opened::kBusy;
  }
  termios settings;
  if (tcgetattr(fd, &settings) != 0) {
    close(fd);
    return Opened::kFailed;
  }
  cfmakeraw(&settings);
  settings.c_cflag &= ~(CSTOPB | CRTSCTS);
  settings.c_cflag |= CLOCAL | CREAD;
  cfsetspeed(&settings, B115200);
  if (tcsetattr(fd, TCSANOW, &settings) != 0 || pipe2(impl_->wake, O_CLOEXEC)) {
    close(fd);
    return Opened::kFailed;
  }
  // Boards with a native USB port wait for DTR. With both set, boards with a
  // bridge chip are not reset. A pseudo-terminal has neither.
  const int lines = TIOCM_DTR | TIOCM_RTS;
  ioctl(fd, TIOCMBIS, &lines);
  tcflush(fd, TCIOFLUSH);
  impl_->fd = fd;
  impl_->closing = false;
  impl_->writer = std::thread(&Impl::WriteQueued, impl_.get());
  return Opened::kOk;
}

bool SerialPort::IsOpen() const { return impl_->fd >= 0; }

void SerialPort::StartReading(std::function<void(Bytes)> data,
                              std::function<void()> lost) {
  StopReading();
  if (!IsOpen()) return;
  const int fd = impl_->fd;
  const int wake = impl_->wake[0];
  impl_->reader = std::thread([fd, wake, data, lost] {
    while (true) {
      pollfd waiting[] = {{fd, POLLIN, 0}, {wake, POLLIN, 0}};
      if (poll(waiting, 2, -1) < 0) {
        if (errno == EINTR) continue;
        break;
      }
      if (waiting[1].revents) {
        char byte;
        if (read(wake, &byte, 1) == 1) return;
        break;
      }
      uint8_t buffer[4096];
      const ssize_t count = read(fd, buffer, sizeof(buffer));
      if (count > 0) {
        data(Bytes(buffer, buffer + count));
      } else if (count == 0 || (errno != EAGAIN && errno != EINTR)) {
        break;
      }
    }
    lost();
  });
}

void SerialPort::StopReading() {
  if (!impl_->reader.joinable()) return;
  const char byte = 0;
  const bool woken = write(impl_->wake[1], &byte, 1) == 1;
  impl_->reader.join();
  // A reader that had already ended leaves the byte behind.
  pollfd left = {impl_->wake[0], POLLIN, 0};
  char drained;
  if (woken && poll(&left, 1, 0) == 1) {
    (void)!read(impl_->wake[0], &drained, 1);
  }
}

void SerialPort::Write(Bytes bytes, std::function<void(bool)> done) {
  if (!IsOpen()) {
    done(false);
    return;
  }
  std::lock_guard<std::mutex> guard(impl_->lock);
  impl_->writes.push_back({std::move(bytes), std::move(done)});
  impl_->changed.notify_one();
}

void SerialPort::Close() {
  if (!IsOpen()) return;
  StopReading();
  {
    std::lock_guard<std::mutex> guard(impl_->lock);
    impl_->closing = true;
    impl_->changed.notify_one();
  }
  impl_->writer.join();
  close(impl_->fd);
  close(impl_->wake[0]);
  close(impl_->wake[1]);
  impl_->fd = -1;
}

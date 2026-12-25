#ifndef RMOBL_SERIAL_PORT_H_
#define RMOBL_SERIAL_PORT_H_

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

// One USB serial device at a time, at 115200 8N1, as RNodes are on USB. Call
// every method from one thread. Callbacks arrive on the port's own threads, so
// they must not call back into it.
class SerialPort {
 public:
  using Bytes = std::vector<uint8_t>;

  struct Device {
    int id;
    std::string name;  // The USB product name.
    std::string path;
  };

  enum class Opened { kOk, kGone, kAccess, kBusy, kFailed };

  // The USB serial devices attached, without opening any.
  static std::vector<Device> List(const std::string& sys = "/sys",
                                  const std::string& dev = "/dev");

  SerialPort();
  ~SerialPort();

  // Closes what was open. The device is held for this process alone.
  Opened Open(const std::string& path);
  bool IsOpen() const;

  // Delivers what arrives. lost is called if the device goes away.
  void StartReading(std::function<void(Bytes)> data,
                    std::function<void()> lost);
  void StopReading();

  // Writes happen in order. done gets false if the bytes could not be written.
  void Write(Bytes bytes, std::function<void(bool)> done);

  // Finishes the writes under way, then closes.
  void Close();

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RMOBL_SERIAL_PORT_H_

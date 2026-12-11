#include <linux/input.h>
#include <sys/file.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <fcntl.h>
#include <poll.h>
#include <unistd.h>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
#include <cstdlib>
#include <cerrno>
#include <cstring>

namespace fs = std::filesystem;
using Clock = std::chrono::steady_clock;
using Group = std::vector<std::string>;
const std::string deviceDirectory = "/dev/input/by-id/";
const Group topDevices = {
    "usb-CX_2.4G_Wireless_Receiver-event-kbd",
    "usb-CX_2.4G_Wireless_Receiver-event-if01",
    "usb-CX_2.4G_Wireless_Receiver-if01-event-mouse",
    "usb-Razer_Razer_DeathAdder_V2_X_HyperSpeed_000000000000-event-mouse",
    "usb-Razer_Razer_DeathAdder_V2_X_HyperSpeed_000000000000-event-if01",
    "usb-Razer_Razer_DeathAdder_V2_X_HyperSpeed_000000000000-event-if03",
    "usb-Razer_Razer_DeathAdder_V2_X_HyperSpeed_000000000000-if01-event-kbd",
    "usb-Razer_Razer_DeathAdder_V2_X_HyperSpeed_000000000000-if01-event-mouse",
    "usb-Razer_Razer_DeathAdder_V2_X_HyperSpeed_000000000000-if02-event-kbd"
};
const Group bottomDevices = {
    "usb-Corsair_Corsair_Gaming_K63_Keyboard_08044021AF961C8260CB1A7AF5001C06-event-kbd",
    "usb-Corsair_Corsair_Gaming_K63_Keyboard_08044021AF961C8260CB1A7AF5001C06-event-if00",
    "usb-Razer_Razer_DeathAdder_Essential-event-mouse",
    "usb-Razer_Razer_DeathAdder_Essential-event-if01",
    "usb-Razer_Razer_DeathAdder_Essential-if01-event-kbd",
    "usb-Razer_Razer_DeathAdder_Essential-if02-event-kbd"
};
const std::string watcherUnit = "dotfiles-standing-keyboard.service";

class FileDescriptor {
public:
    explicit FileDescriptor(int descriptor) : descriptor_(descriptor) {
        if (descriptor_ < 0) {
            throw std::runtime_error(std::strerror(errno));
        }
    }

    ~FileDescriptor() {
        close(descriptor_);
    }

    FileDescriptor(const FileDescriptor&) = delete;
    FileDescriptor& operator=(const FileDescriptor&) = delete;

    int get() const {
        return descriptor_;
    }

private:
    int descriptor_;
};

int runCommand(const std::vector<std::string>& arguments) {
    std::vector<char*> command;
    for (const auto& argument : arguments) {
        command.push_back(const_cast<char*>(argument.c_str()));
    }
    command.push_back(nullptr);

    const pid_t child = fork();
    if (child < 0) {
        throw std::runtime_error("fork failed");
    }
    if (child == 0) {
        execvp(command.front(), command.data());
        _exit(127);
    }

    int status = 0;
    while (waitpid(child, &status, 0) < 0) {
        if (errno != EINTR) {
            throw std::runtime_error("waitpid failed");
        }
    }
    return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}

fs::path inhibitedPath(const std::string& device) {
    const auto node = fs::canonical(deviceDirectory + device);
    return fs::path("/sys/class/input") / node.filename() / "device/inhibited";
}

void setInhibited(const std::string& device, bool inhibited) {
    const auto path = inhibitedPath(device);
    std::ofstream stream(path);
    stream << (inhibited ? '1' : '0');
    stream.close();
    if (!stream) {
        throw std::runtime_error("Cannot write " + path.string());
    }
}

bool isInhibited(const std::string& device) {
    std::ifstream stream(inhibitedPath(device));
    int value = 0;
    if (!(stream >> value)) {
        throw std::runtime_error("Cannot read device state: " + device);
    }
    return value != 0;
}

bool resetDevices() {
    bool success = true;
    for (const auto* group : {&topDevices, &bottomDevices}) {
        for (const auto& device : *group) {
            try {
                setInhibited(device, false);
            } catch (const std::exception& error) {
                std::cerr << error.what() << '\n';
                success = false;
            }
        }
    }
    return success;
}

void notify(const std::string& message) {
    std::cout << message << '\n';
    try {
        runCommand({"notify-send", "Standing Mode", message});
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
    }
}

constexpr auto holdDuration = std::chrono::seconds(5);
constexpr std::size_t bitsPerWord = sizeof(unsigned long) * 8;

bool containsPause(const unsigned long* keys) {
    return (keys[KEY_PAUSE / bitsPerWord] &
            (1UL << (KEY_PAUSE % bitsPerWord))) != 0;
}

class PauseHold {
public:
    void consume(const input_event& event) {
        if (event.type == EV_SYN && event.code == SYN_DROPPED) {
            dropped_ = true;
            held_ = false;
        } else if (dropped_) {
            if (event.type == EV_SYN && event.code == SYN_REPORT) {
                dropped_ = false;
            }
        } else if (event.type == EV_KEY && event.code == KEY_PAUSE) {
            if (event.value == 1) {
                held_ = true;
                deadline_ = Clock::now() + holdDuration;
            } else if (event.value == 0) {
                held_ = false;
            }
        }
    }

    int timeout() const {
        if (!held_) {
            return -1;
        }
        const auto remaining = std::chrono::duration_cast<std::chrono::milliseconds>(
            deadline_ - Clock::now()).count();
        return remaining > 0 ? static_cast<int>(remaining + 1) : 0;
    }

    bool expired() {
        if (!held_ || Clock::now() < deadline_) {
            return false;
        }
        held_ = false;
        return true;
    }

private:
    bool held_ = false;
    bool dropped_ = false;
    Clock::time_point deadline_{};
};

void watchKeyboard(const std::string& device, const std::string& executable,
                   const fs::path& readyPath) {
    FileDescriptor keyboard(open((deviceDirectory + device).c_str(),
                                 O_RDONLY | O_NONBLOCK | O_CLOEXEC));
    unsigned long keys[(KEY_MAX + bitsPerWord) / bitsPerWord] = {};

    if (ioctl(keyboard.get(), EVIOCGBIT(EV_KEY, sizeof keys), keys) < 0 ||
        !containsPause(keys)) {
        throw std::runtime_error("KEY_PAUSE unavailable");
    }
    if (ioctl(keyboard.get(), EVIOCGRAB, 1) < 0) {
        throw std::runtime_error("Keyboard grab failed");
    }

    // Publish readiness only after acquiring the exclusive grab.
    const auto temporaryPath = readyPath.string() + ".tmp";
    std::ofstream ready(temporaryPath);
    ready << getpid();
    ready.close();
    if (!ready) {
        throw std::runtime_error("Ready file failed");
    }
    fs::rename(temporaryPath, readyPath);

    PauseHold hold;
    pollfd descriptor{keyboard.get(), POLLIN, 0};

    for (;;) {
        const int result = poll(&descriptor, 1, hold.timeout());
        if (result < 0) {
            if (errno == EINTR) {
                continue;
            }
            throw std::runtime_error("poll failed");
        }
        if (descriptor.revents & (POLLERR | POLLHUP | POLLNVAL)) {
            throw std::runtime_error("Keyboard disconnected");
        }
        if (descriptor.revents & POLLIN) {
            input_event event{};
            ssize_t count;
            while ((count = read(keyboard.get(), &event, sizeof event)) ==
                   static_cast<ssize_t>(sizeof event)) {
                hold.consume(event);
            }
            if (count == 0 || count > 0 ||
                (count < 0 && errno != EAGAIN && errno != EINTR)) {
                throw std::runtime_error("Keyboard read failed");
            }
        }

        if (hold.expired()) {
            if (ioctl(keyboard.get(), EVIOCGKEY(sizeof keys), keys) < 0) {
                throw std::runtime_error("Key state failed");
            }
            if (containsPause(keys)) {
                // The transition must survive stopping this watcher unit.
                runCommand({"systemd-run", "--user", "--collect", "--quiet",
                            executable, "from-hold", std::to_string(getpid())});
            }
        }
    }
}

void stopWatcher(const fs::path& readyPath) {
    runCommand({"systemctl", "--user", "stop", watcherUnit});
    fs::remove(readyPath);
}

void validateDevices() {
    for (const auto* group : {&topDevices, &bottomDevices}) {
        for (const auto& device : *group) {
            if (access(inhibitedPath(device).c_str(), W_OK) < 0) {
                throw std::runtime_error("Device not writable: " + device);
            }
        }
    }
}

void switchMode(bool currentlyOn, const std::string& executable,
                const fs::path& readyPath) {
    validateDevices();
    const auto& active = currentlyOn ? bottomDevices : topDevices;
    const auto& inactive = currentlyOn ? topDevices : bottomDevices;

    try {
        stopWatcher(readyPath);
        for (const auto& device : active) {
            setInhibited(device, false);
        }

        // Keep the primary keyboard readable; inhibit the other interfaces.
        setInhibited(inactive.front(), false);
        if (runCommand({"systemd-run", "--user", "--collect", "--quiet",
                        "--unit=" + watcherUnit, executable, "watch",
                        inactive.front()}) != 0) {
            throw std::runtime_error("Watcher launch failed");
        }

        for (int attempt = 0; attempt < 50 && !fs::exists(readyPath); ++attempt) {
            usleep(100000);
        }
        if (!fs::exists(readyPath) ||
            runCommand({"systemctl", "--user", "is-active", "--quiet", watcherUnit}) != 0) {
            throw std::runtime_error("Watcher not ready");
        }

        for (std::size_t index = 1; index < inactive.size(); ++index) {
            setInhibited(inactive[index], true);
        }
    } catch (...) {
        try {
            stopWatcher(readyPath);
        } catch (const std::exception& error) {
            std::cerr << error.what() << '\n';
        }
        resetDevices();
        throw;
    }

    notify(currentlyOn ? "OFF" : "ON");
}

int main(int argc, char** argv) {
    try {
        const char* runtime = std::getenv("XDG_RUNTIME_DIR");
        if (!runtime) {
            throw std::runtime_error("XDG_RUNTIME_DIR missing");
        }

        const auto directory = fs::path(runtime) / "standing-mode";
        fs::create_directory(directory);
        fs::permissions(directory, fs::perms::owner_all);
        const auto readyPath = directory / "ready";
        const auto executable = fs::canonical("/proc/self/exe").string();
        const std::string command = argc > 1 ? argv[1] : "toggle";

        if (command == "watch" && argc == 3) {
            watchKeyboard(argv[2], executable, readyPath);
            return 0;
        }

        FileDescriptor lock(open((directory / "lock").c_str(),
                                 O_CREAT | O_RDWR | O_CLOEXEC, 0600));
        if (flock(lock.get(), LOCK_EX | LOCK_NB) < 0) {
            if (errno == EWOULDBLOCK) {
                return 0;
            }
            throw std::runtime_error("Lock failed");
        }

        if (command == "from-hold") {
            std::string watcherPid;
            std::ifstream(readyPath) >> watcherPid;
            if (argc != 3 || watcherPid != argv[2]) {
                return 0;
            }
        } else if (command != "toggle" && command != "reset" && command != "status") {
            std::cerr << "Usage: standing-mode [toggle|reset|status]\n";
            return 2;
        }

        if (command == "reset") {
            stopWatcher(readyPath);
            const bool success = resetDevices();
            notify(success ? "RESET" : "RESET INCOMPLETE");
            return success ? 0 : 1;
        }

        const bool currentlyOn = isInhibited(bottomDevices[1]);
        if (command == "status") {
            std::cout << (currentlyOn ? "ON" : "OFF") << '\n';
            return 0;
        }

        switchMode(currentlyOn, executable, readyPath);
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}

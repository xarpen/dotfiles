#include <gio/gio.h>
#include <libudev.h>
#include <linux/input.h>
#include <sys/ioctl.h>
#include <fcntl.h>
#include <poll.h>
#include <unistd.h>
#include <signal.h>

#include <chrono>
#include <cerrno>
#include <cstring>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <map>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace fs = std::filesystem;
using Clock = std::chrono::steady_clock;

constexpr auto holdDuration = std::chrono::seconds(5);
constexpr auto scanInterval = std::chrono::milliseconds(250);
constexpr std::size_t bitsPerWord = sizeof(unsigned long) * 8;
constexpr char serviceName[] = "standing-mode.service";

enum class Desk { Bottom, Top };

struct Hardware {
    const char* vendor;
    const char* product;
    Desk desk;
    bool keyboard;
};

constexpr Hardware hardware[] = {
    {"3554", "fa09", Desk::Top, true},
    {"1532", "009c", Desk::Top, false},
    {"1b1c", "1b40", Desk::Bottom, true},
    {"1532", "0098", Desk::Bottom, false}
};

volatile sig_atomic_t requestedToggle = 0;
volatile sig_atomic_t requestedReset = 0;
volatile sig_atomic_t stopping = 0;

void handleSignal(int signal) {
    if (signal == SIGUSR1) {
        requestedToggle = 1;
    } else if (signal == SIGUSR2) {
        requestedReset = 1;
    } else {
        stopping = 1;
    }
}

void installSignals() {
    struct sigaction action{};
    action.sa_handler = handleSignal;
    sigemptyset(&action.sa_mask);
    for (int signal : {SIGUSR1, SIGUSR2, SIGTERM, SIGINT}) {
        if (sigaction(signal, &action, nullptr) < 0) {
            throw std::runtime_error("Cannot install signal handler");
        }
    }
}

bool containsPause(const unsigned long* keys) {
    return (keys[KEY_PAUSE / bitsPerWord] &
            (1UL << (KEY_PAUSE % bitsPerWord))) != 0;
}

std::string property(udev_device* device, const char* name) {
    const char* value = udev_device_get_property_value(device, name);
    return value ? value : "";
}

struct Device {
    std::string node;
    Desk desk;
    bool keyboard;
    int fd = -1;
    bool grabbed = false;
    bool pauseCapable = false;
    bool held = false;
    bool consumed = false;
    bool dropped = false;
    Clock::time_point deadline{};

    Device(std::string path, Desk group, bool isKeyboard)
        : node(std::move(path)), desk(group), keyboard(isKeyboard) {
        fd = open(node.c_str(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) {
            throw std::runtime_error(node + ": open: " + std::strerror(errno));
        }
        unsigned long keys[(KEY_MAX + bitsPerWord) / bitsPerWord] = {};
        pauseCapable = keyboard &&
            ioctl(fd, EVIOCGBIT(EV_KEY, sizeof keys), keys) >= 0 &&
            containsPause(keys);
        if (pauseCapable && ioctl(fd, EVIOCGKEY(sizeof keys), keys) >= 0) {
            held = containsPause(keys);
            consumed = held;
        }
    }

    ~Device() {
        close(fd); // Closing the descriptor also releases EVIOCGRAB.
    }

    Device(const Device&) = delete;
    Device& operator=(const Device&) = delete;

    void grab(bool enable) {
        if (grabbed == enable) {
            return;
        }
        if (ioctl(fd, EVIOCGRAB, enable ? 1 : 0) < 0) {
            throw std::runtime_error(node + ": EVIOCGRAB: " + std::strerror(errno));
        }
        grabbed = enable;
    }

    bool pauseDown() const {
        unsigned long keys[(KEY_MAX + bitsPerWord) / bitsPerWord] = {};
        return ioctl(fd, EVIOCGKEY(sizeof keys), keys) >= 0 && containsPause(keys);
    }
};

using Devices = std::map<std::string, std::unique_ptr<Device>>;

bool discover(udev* context, Devices& devices) {
    std::unique_ptr<udev_enumerate, decltype(&udev_enumerate_unref)> enumeration(
        udev_enumerate_new(context), udev_enumerate_unref);
    if (!enumeration || udev_enumerate_add_match_subsystem(enumeration.get(), "input") < 0 ||
        udev_enumerate_scan_devices(enumeration.get()) < 0) {
        throw std::runtime_error("Input enumeration failed");
    }

    std::map<std::string, const Hardware*> found;
    udev_list_entry* entry;
    udev_list_entry_foreach(entry, udev_enumerate_get_list_entry(enumeration.get())) {
        std::unique_ptr<udev_device, decltype(&udev_device_unref)> device(
            udev_device_new_from_syspath(context, udev_list_entry_get_name(entry)),
            udev_device_unref);
        if (!device) {
            continue;
        }
        const char* node = udev_device_get_devnode(device.get());
        if (!node || std::string(node).rfind("/dev/input/event", 0) != 0) {
            continue;
        }
        for (const auto& match : hardware) {
            if (property(device.get(), "ID_VENDOR_ID") == match.vendor &&
                property(device.get(), "ID_MODEL_ID") == match.product) {
                found.emplace(node, &match);
                break;
            }
        }
    }

    bool complete = true;
    for (auto it = devices.begin(); it != devices.end();) {
        if (!found.count(it->first)) {
            it = devices.erase(it);
        } else {
            ++it;
        }
    }
    for (const auto& [node, match] : found) {
        if (!devices.count(node)) {
            try {
                devices.emplace(node, std::make_unique<Device>(
                    node, match->desk, match->keyboard));
            } catch (const std::exception& error) {
                std::cerr << error.what() << '\n';
                complete = false;
            }
        }
    }
    return complete;
}

bool hasKeyboard(const Devices& devices, Desk desk) {
    for (const auto& [node, device] : devices) {
        if (device->desk == desk && device->pauseCapable) {
            return true;
        }
    }
    return false;
}

void releaseAll(Devices& devices) {
    for (auto& [node, device] : devices) {
        try {
            device->grab(false);
        } catch (const std::exception& error) {
            std::cerr << error.what() << '\n';
        }
    }
}

void applyInputMode(Devices& devices, Desk active, bool enabled) {
    // Release the active desk before grabbing anything else.
    for (auto& [node, device] : devices) {
        if (!enabled || device->desk == active) {
            device->grab(false);
        }
    }
    if (enabled) {
        for (auto& [node, device] : devices) {
            if (device->desk != active) {
                device->grab(true);
            }
        }
    }
}
// Mutter uses a fresh configuration serial for each display transaction.
void configureDisplays(bool standing) {
    GError* error = nullptr;
    GDBusConnection* raw = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
    if (!raw) {
        std::string message = error ? error->message : "Session bus unavailable";
        g_clear_error(&error);
        throw std::runtime_error(message);
    }
    const auto releaseBus = [](GDBusConnection* bus) { g_object_unref(bus); };
    std::unique_ptr<GDBusConnection, decltype(releaseBus)> bus(raw, releaseBus);
    const auto releaseVariant = [](GVariant* value) { g_variant_unref(value); };
    using Variant = std::unique_ptr<GVariant, decltype(releaseVariant)>;

    auto call = [&](const char* method, GVariant* arguments) {
        GError* failure = nullptr;
        GVariant* result = g_dbus_connection_call_sync(
            bus.get(), "org.gnome.Mutter.DisplayConfig",
            "/org/gnome/Mutter/DisplayConfig", "org.gnome.Mutter.DisplayConfig",
            method, arguments, nullptr, G_DBUS_CALL_FLAGS_NONE, 10000,
            nullptr, &failure);
        if (!result) {
            std::string message = failure ? failure->message : method;
            g_clear_error(&failure);
            throw std::runtime_error(message);
        }
        return Variant(result, releaseVariant);
    };

    auto state = call("GetCurrentState", nullptr);
    Variant serialValue(g_variant_get_child_value(state.get(), 0), releaseVariant);
    Variant monitors(g_variant_get_child_value(state.get(), 1), releaseVariant);
    const guint32 serial = g_variant_get_uint32(serialValue.get());

    struct Display {
        const char* vendor;
        const char* product;
        const char* serial;
        int x;
        bool primary;
    };
    const Display displays[] = {
        {"DEL", "DELL U2424H", "B4VRNF4", 0, true},
        {"DEL", "DELL U2417H", "XVNNT87ND2FL", 1920, false},
        {"AUS", "ASUS XG17A", "0x0000e84d", 3840, false}
    };

    GVariantBuilder logical;
    g_variant_builder_init(&logical, G_VARIANT_TYPE("a(iiduba(ssa{sv}))"));
    try {
        for (std::size_t index = 0; index < (standing ? 3U : 2U); ++index) {
            const auto& display = displays[index];
            std::string connector;
            bool modeAvailable = false;
            for (gsize i = 0; i < g_variant_n_children(monitors.get()); ++i) {
                Variant monitor(g_variant_get_child_value(monitors.get(), i), releaseVariant);
                Variant spec(g_variant_get_child_value(monitor.get(), 0), releaseVariant);
                const gchar *port, *vendor, *product, *id;
                g_variant_get(spec.get(), "(&s&s&s&s)", &port, &vendor, &product, &id);
                if (std::string(vendor) != display.vendor ||
                    std::string(product) != display.product ||
                    std::string(id) != display.serial) {
                    continue;
                }
                connector = port;
                Variant modes(g_variant_get_child_value(monitor.get(), 1), releaseVariant);
                for (gsize j = 0; j < g_variant_n_children(modes.get()); ++j) {
                    Variant mode(g_variant_get_child_value(modes.get(), j), releaseVariant);
                    Variant modeId(g_variant_get_child_value(mode.get(), 0), releaseVariant);
                    if (std::string(g_variant_get_string(modeId.get(), nullptr)) ==
                        "1920x1080@60.000") {
                        modeAvailable = true;
                        break;
                    }
                }
                break;
            }
            if (connector.empty() || !modeAvailable) {
                throw std::runtime_error(std::string("Display or mode unavailable: ") + display.product);
            }

            GVariantBuilder physical;
            g_variant_builder_init(&physical, G_VARIANT_TYPE("a(ssa{sv})"));
            GVariantBuilder properties;
            g_variant_builder_init(&properties, G_VARIANT_TYPE("a{sv}"));
            g_variant_builder_add(&physical, "(ss@a{sv})", connector.c_str(),
                                  "1920x1080@60.000", g_variant_builder_end(&properties));
            g_variant_builder_add(&logical, "(iidub@a(ssa{sv}))",
                                  display.x, 0, 1.0, guint32{0},
                                  static_cast<gboolean>(display.primary),
                                  g_variant_builder_end(&physical));
        }
    } catch (...) {
        g_variant_builder_clear(&logical);
        throw;
    }

    GVariantBuilder properties;
    g_variant_builder_init(&properties, G_VARIANT_TYPE("a{sv}"));
    g_variant_builder_add(&properties, "{sv}", "layout-mode", g_variant_new_uint32(1));
    // Temporary application avoids overwriting GNOME's saved monitor preferences.
    call("ApplyMonitorsConfig", g_variant_new("(uu@a(iiduba(ssa{sv}))@a{sv})",
         serial, guint32{1}, g_variant_builder_end(&logical),
         g_variant_builder_end(&properties)));
}


void publishStatus(const fs::path& path, const char* status) {
    std::ofstream stream(path);
    stream << status << '\n';
}

void runService(const fs::path& statusPath) {
    installSignals();
    std::unique_ptr<udev, decltype(&udev_unref)> context(udev_new(), udev_unref);
    if (!context) {
        throw std::runtime_error("Cannot initialize udev");
    }

    Devices devices;
    Desk active = Desk::Bottom;
    bool enabled = true;
    bool displayPending = true;
    auto nextScan = Clock::now();

    while (!stopping) {
        if (Clock::now() >= nextScan) {
            const bool complete = discover(context.get(), devices);
            nextScan = Clock::now() + scanInterval;
            try {
                const bool safe = complete && hasKeyboard(devices, active);
                applyInputMode(devices, active, enabled && safe);
                publishStatus(statusPath, !enabled ? "RESET" :
                    !safe ? "WAITING FOR KEYBOARD" : active == Desk::Top ? "ON" : "OFF");
            } catch (const std::exception& error) {
                std::cerr << error.what() << '\n';
                releaseAll(devices);
                publishStatus(statusPath, "INPUT ERROR");
            }
        }

        std::vector<pollfd> descriptors;
        std::vector<std::string> nodes;
        for (const auto& [node, device] : devices) {
            descriptors.push_back({device->fd, POLLIN, 0});
            nodes.push_back(node);
        }
        const int result = poll(descriptors.data(), descriptors.size(), 50);
        if (result < 0 && errno != EINTR) {
            throw std::runtime_error("poll failed");
        }

        bool toggle = requestedToggle != 0;
        requestedToggle = 0;
        if (requestedReset) {
            requestedReset = 0;
            enabled = false;
            active = Desk::Bottom;
            releaseAll(devices);
            displayPending = true;
            toggle = false;
        }

        for (std::size_t i = 0; i < descriptors.size(); ++i) {
            auto& device = *devices.at(nodes[i]);
            const auto events = descriptors[i].revents;
            if (events & (POLLERR | POLLHUP | POLLNVAL)) {
                devices.erase(nodes[i]);
                nextScan = Clock::now();
                continue;
            }
            if (events & POLLIN) {
                input_event event{};
                while (read(device.fd, &event, sizeof event) == sizeof event) {
                    if (event.type == EV_SYN && event.code == SYN_DROPPED) {
                        device.dropped = true;
                        device.held = false;
                    } else if (device.dropped) {
                        if (event.type == EV_SYN && event.code == SYN_REPORT) {
                            device.dropped = false;
                            device.held = device.pauseDown();
                            device.consumed = device.held;
                        }
                    } else if (device.pauseCapable && event.type == EV_KEY &&
                               event.code == KEY_PAUSE) {
                        if (event.value == 0) {
                            device.held = false;
                            device.consumed = false;
                        } else if (event.value == 1 && !device.held) {
                            device.held = true;
                            device.deadline = Clock::now() + holdDuration;
                            if (device.desk == active || !enabled) {
                                toggle = true;
                                device.consumed = true;
                            }
                        }
                    }
                }
            }
            if (device.held && !device.consumed && !device.dropped &&
                Clock::now() >= device.deadline && device.pauseDown()) {
                device.consumed = true;
                toggle = true;
            }
        }

        if (toggle) {
            const Desk target = active == Desk::Top ? Desk::Bottom : Desk::Top;
            if (hasKeyboard(devices, target)) {
                try {
                    applyInputMode(devices, target, true);
                    active = target;
                    enabled = true;
                    displayPending = true;
                    for (auto& [node, device] : devices) {
                        if (device->held) {
                            device->consumed = true;
                        }
                    }
                } catch (const std::exception& error) {
                    std::cerr << error.what() << '\n';
                    releaseAll(devices);
                    enabled = false;
                }
            } else {
                std::cerr << "Target keyboard unavailable; switch ignored\n";
            }
        }

        if (displayPending) {
            try {
                configureDisplays(active == Desk::Top && enabled);
                displayPending = false;
            } catch (const std::exception& error) {
                std::cerr << "Display configuration: " << error.what() << '\n';
                displayPending = false;
            }
        }
    }
    releaseAll(devices);
    fs::remove(statusPath);
}

int main(int argc, char** argv) {
    try {
        const char* runtime = std::getenv("XDG_RUNTIME_DIR");
        if (!runtime) {
            throw std::runtime_error("XDG_RUNTIME_DIR missing");
        }
        const auto statusPath = fs::path(runtime) / "standing-mode.status";
        const std::string command = argc > 1 ? argv[1] : "toggle";
        if (command == "service") {
            runService(statusPath);
            return 0;
        }
        if (command == "status") {
            std::ifstream status(statusPath);
            std::string value;
            if (!std::getline(status, value)) {
                std::cerr << "Service not running\n";
                return 1;
            }
            std::cout << value << '\n';
            return 0;
        }
        if (command == "toggle" || command == "reset") {
            const char* signal = command == "toggle" ? "--signal=SIGUSR1" : "--signal=SIGUSR2";
            execlp("systemctl", "systemctl", "--user", "kill", "--kill-whom=main",
                   signal, serviceName, static_cast<char*>(nullptr));
            throw std::runtime_error("Cannot execute systemctl");
        }
        std::cerr << "Usage: standing-mode [toggle|reset|status]\n";
        return 2;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}

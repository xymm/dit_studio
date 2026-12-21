#include "frame_contract.hpp"

namespace dit {

std::optional<FrameDescriptor> validate_frame(FrameDescriptor frame) noexcept {
    if (frame.width == 0 || frame.height == 0) return std::nullopt;
    return frame;
}

std::string_view signal_label(SignalState state) noexcept {
    switch (state) {
    case SignalState::no_device: return "No device";
    case SignalState::awaiting_frame: return "Waiting for frame";
    case SignalState::live: return "Live";
    case SignalState::lost: return "Signal lost";
    case SignalState::error: return "Error";
    }
    return "Unknown";
}

} // namespace dit

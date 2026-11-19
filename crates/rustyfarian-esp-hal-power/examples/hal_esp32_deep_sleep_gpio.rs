//! ESP32 (WROOM / Feather V2) — Button-Pin Deep-Sleep GPIO Wake Example (esp-hal)
//!
//! Sleeps in deep sleep until the wake input on the button pin (GPIO4) goes HIGH or a timer
//! (60 s) fires, then logs the reset reason and wake cause and sleeps again.
//! It exercises `try_sleep`: while the input is still HIGH after a wake (a held jumper or
//! button), `try_sleep` is rejected and the example retries every 50 ms until the input
//! releases.
//!
//! ## Board
//!
//! - **Chip:** ESP32 (Xtensa LX6), ESP32-WROOM-32 module or Adafruit ESP32 Feather V2 (GPIO4 is A5).
//! - **Console:** the USB-UART bridge on UART0; `esp-println` prints there.
//! - **Wake pin:** GPIO4 is the pogo-set button pin on both boards (rustyfarian-ci
//!   `conventions/pogo.md`); it is an RTC pad, so the wake goes through EXT1 and the wake cause
//!   is `WakeCause::Ext1` with bit 4 set.
//!
//! ## Wiring
//!
//! | Signal      | Connection                                                   |
//! |:------------|:-------------------------------------------------------------|
//! | Wake input  | GPIO4 (Feather A5): a jumper or button to 3V3, never to 5V   |
//! | Pull-down   | internal, set by the example; no external resistor           |
//!
//! The pull-down is the pull *against* the wake level: the wake level is HIGH, so the pin rests LOW.
//! No external pull on GPIO4: a pull-up keeps the default build awake, and a pull-down defeats the `anylow` pull-up.
//! So ESP32 rigs do not fit the 10 kΩ button-pin pull-up of the pogo convention; its internal pull-up held through sleep on GPIO25 in `esp32-feather/anylow`.
//! The pogo-set button (a B3F to GND, active-low) wakes the `anylow` variant, not this default build.
//! A 5 V part such as an HC-SR501 PIR belongs on the 5V pogo (GPIO25), which this example does not arm.
//!
//! ## Run
//!
//! ```shell
//! just run-hal-esp32 hal_esp32_deep_sleep_gpio
//! ```
//!
//! ## Expected output (serial monitor)
//!
//! ```text
//! Reset reason: DeepSleep
//! Wake cause: Ext1 — fired pins: 0x10, GPIO4 fired: true
//! GPIO4 level before sleep: High
//! RTC rtc_us=<n>
//! Sleeping: GPIO4 AnyHigh + 60000 ms timer
//! RTC rtc_us=<n>
//! try_sleep rejected (first): <error>, kind=Rejected
//! ```
//!
//! When the input releases, `try_sleep` succeeds and the chip sleeps again.
//! After a power-on the first lines read `Reset reason: PowerOn` and `Wake cause: PowerOn`.
//! `RTC rtc_us` is [`EspHalRtcClock`]: it restarts at a power-on and keeps counting through deep
//! sleep, so after a timer wake the first value minus the last value before sleeping is the slept
//! time plus the boot.
//!
//! ## Bench variants
//!
//! `BENCH_VARIANT` at build time selects the wake configuration; the bench names it as
//! `<example>--<variant>` (`just bench-build`), and an unknown value fails the build.
//!
//! | `BENCH_VARIANT` | Wake                        | Pull | Expected                                         |
//! |:----------------|:----------------------------|:-----|:-------------------------------------------------|
//! | unset           | GPIO4 `AnyHigh`             | down | as above                                         |
//! | `anylow`        | GPIO4 `AnyLow`              | up   | GPIO4 to GND wakes with `Ext1` bit 4             |
//! | `anylow-multi`  | GPIO4 + GPIO26 `AnyLow`     | up   | `try_sleep failed: … kind=Unsupported`, then a timer-only sleep |

#![no_std]
#![no_main]

esp_bootloader_esp_idf::esp_app_desc!();

use esp_hal::{
    delay::Delay,
    gpio::{Input, InputConfig, Pull},
    system::software_reset,
};
use esp_println::println;
use rustyfarian_esp_hal_power::{
    Error, EspHalResetReasonSource, EspHalRtcClock, EspHalSleepManager, EspHalWakeCauseSource,
    GpioWakeLevel, ResetReasonSource, SleepErrorKind, SleepManager, WakeCause, WakeCauseSource,
    WakeSource,
};

/// Wake input pin (the pogo-set button pin); bit position in the wake mask.
const WAKE_PIN: u8 = 4;

/// Timer fallback in ms.
const TIMER_MS: u64 = 60_000;

/// Delay between rejected `try_sleep` attempts.
const RETRY_DELAY_MS: u32 = 50;

/// Log a compact count line every this many rejections.
const LOG_EVERY: u32 = 20;

/// Second wake pin of the `anylow-multi` variant (Feather V2 pin A0).
const SECOND_PIN: u8 = 26;

/// Wake configuration chosen at build time by `BENCH_VARIANT` (`just bench-build NAME--VARIANT`).
#[derive(Clone, Copy, PartialEq, Eq)]
enum Variant {
    /// Unset: GPIO4 `AnyHigh` with a pull-down (the default).
    High,
    /// `anylow`: GPIO4 `AnyLow` with a pull-up.
    Low,
    /// `anylow-multi`: GPIO4 + GPIO26 `AnyLow`; `try_sleep` must refuse it (`AnyLowMultiplePins`).
    LowMulti,
}

/// Byte-string equality usable in a const context.
use stoker::bench::variant_index;

/// The build's wake configuration: `BENCH_VARIANT` at build time (`anylow`, `anylow-multi`),
/// else the high-level wake; an unknown value fails the build.
const VARIANT: Variant =
    match variant_index(option_env!("BENCH_VARIANT"), &["anylow", "anylow-multi"]) {
        None => Variant::High,
        Some(0) => Variant::Low,
        _ => Variant::LowMulti,
    };
/// Wake on a low level (pull-up) instead of a high one (pull-down).
const WAKE_LOW: bool = !matches!(VARIANT, Variant::High);
/// Arm GPIO26 as a second wake pin.
const MULTI: bool = matches!(VARIANT, Variant::LowMulti);
/// Wake pins as printed in the `Sleeping:` line.
const PINS_LABEL: &str = if MULTI { "GPIO4+GPIO26" } else { "GPIO4" };
/// Wake level as printed in the `Sleeping:` line.
const LEVEL_LABEL: &str = if WAKE_LOW { "AnyLow" } else { "AnyHigh" };
/// EXT1 pin mask of the build.
const PIN_MASK: u64 = if MULTI {
    (1 << WAKE_PIN) | (1 << SECOND_PIN)
} else {
    1 << WAKE_PIN
};

/// Prints the message and restarts: unattended hardware must recover, not hang.
#[panic_handler]
fn panic(info: &core::panic::PanicInfo) -> ! {
    println!("PANIC: {}", info);
    Delay::new().delay_millis(50);
    software_reset()
}

#[esp_hal::main]
fn main() -> ! {
    let peripherals = esp_hal::init(esp_hal::Config::default());
    let delay = Delay::new();

    // The pull against the wake level; the drivers live until the chip sleeps or restarts.
    let pull = if WAKE_LOW { Pull::Up } else { Pull::Down };
    let mut wake = Input::new(peripherals.GPIO4, InputConfig::default().with_pull(pull));
    let mut second =
        MULTI.then(|| Input::new(peripherals.GPIO26, InputConfig::default().with_pull(pull)));

    // Capture the wake cause first (ADR-001): a rejected sleep attempt overwrites the wake record.
    let wake_cause = EspHalWakeCauseSource::capture(&[&wake]).last_wake_cause();
    println!(
        "Reset reason: {:?}",
        EspHalResetReasonSource.last_reset_reason()
    );
    match wake_cause {
        WakeCause::Ext1(m) => println!(
            "Wake cause: Ext1 — fired pins: 0x{:x}, GPIO{} fired: {}",
            m.0,
            WAKE_PIN,
            m.contains_pin(WAKE_PIN)
        ),
        other => println!("Wake cause: {:?}", other),
    }
    println!("GPIO{} level before sleep: {:?}", WAKE_PIN, wake.level());
    if let Some(p2) = &second {
        println!("GPIO{} level before sleep: {:?}", SECOND_PIN, p2.level());
    }
    // The RTC clock keeps counting through deep sleep: the next boot's value minus the last
    // value before sleeping is the slept time plus the boot.
    println!("RTC rtc_us={}", EspHalRtcClock::now_us());

    let mut manager = EspHalSleepManager::new(peripherals.LPWR);
    let sources = [
        WakeSource::GpioLevel {
            pin_mask: PIN_MASK,
            level: if WAKE_LOW {
                GpioWakeLevel::AnyLow
            } else {
                GpioWakeLevel::AnyHigh
            },
        },
        WakeSource::Timer {
            duration_ms: TIMER_MS,
        },
    ];

    println!(
        "Sleeping: {} {} + {} ms timer",
        PINS_LABEL, LEVEL_LABEL, TIMER_MS
    );
    println!("RTC rtc_us={}", EspHalRtcClock::now_us());

    let mut rejected: u32 = 0;
    loop {
        // On success the chip is asleep and this call does not return.
        let res = match second.as_mut() {
            Some(p2) => manager
                .bind_wake_pins(&mut [&mut wake, p2])
                .try_sleep(&sources),
            None => manager.bind_wake_pins(&mut [&mut wake]).try_sleep(&sources),
        };
        match res {
            // Only reachable if the platform returned without sleeping.
            Ok(()) => break,
            Err(e) if e.kind() == SleepErrorKind::Rejected => {
                rejected += 1;
                if rejected == 1 {
                    println!("try_sleep rejected (first): {e}, kind={:?}", e.kind());
                } else if rejected.is_multiple_of(LOG_EVERY) {
                    println!("try_sleep rejected: {} so far", rejected);
                }
                delay.delay_millis(RETRY_DELAY_MS);
            }
            Err(e) => {
                println!(
                    "try_sleep failed: {e}, kind={:?} — falling back to a timer-only sleep",
                    e.kind()
                );
                // A restart would retry the same failing configuration in a loop, so sleep
                // on the timer alone; sleep() does not return unless that fails too.
                let mut none: [&mut Input<'_>; 0] = [];
                if let Err(e) = manager
                    .bind_wake_pins(&mut none)
                    .sleep(&[WakeSource::Timer {
                        duration_ms: TIMER_MS,
                    }])
                {
                    println!("timer-only sleep failed: {e} — restarting");
                    delay.delay_millis(50);
                    software_reset();
                }
            }
        }
    }

    // try_sleep returned Ok without sleeping; do not stay awake on battery.
    delay.delay_millis(50);
    software_reset()
}

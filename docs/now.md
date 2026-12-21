# Текущее состояние

- Этап 0 реализован: C++20/CMake-проект, минимальная Objective-C++/AppKit app, переносимый контракт метаданных кадра/поворота/состояния и CTest.
- Проверено на Apple Silicon: `cmake -S . -B build -DCMAKE_BUILD_TYPE=Debug`, `cmake --build build --parallel`, `ctest --test-dir build --output-on-failure --no-tests=error`; тест прошёл. AppKit-приложение собрано и запущено.
- Прототипа камеры пока нет: этап 1 не начат. Камера/выбор режима, кадры, FPS, disconnect/reconnect и GPU не реализованы и не проверялись.
- Следующий шаг: выбрать UVC-устройство и реализовать macOS capture spike (обнаружение, разрешения, callbacks, корректный stop/restart); затем представить кадр в окне.
- Исходные требования: [приёмка прототипа](roadmap-testing.md#приёмка-прототипа).
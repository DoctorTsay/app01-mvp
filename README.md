[README.md](https://github.com/user-attachments/files/35812887/README.md)
# Финансы MVP

Приложение для ведения личных финансов. Сборка APK выполняется в GitHub Actions,
локальный Flutter SDK не нужен.

## Сборка

1. Все файлы проекта загружены в репозиторий GitHub.
2. Откройте вкладку Actions и запустите workflow Build APK (Run workflow)
   или просто сделайте push в ветку main.
3. Через 3-6 минут в завершённом запуске появится артефакт finance-debug-apk.
4. Скачайте ZIP, распакуйте - внутри app-debug.apk.
5. Перекиньте APK на телефон и установите, разрешив установку
   из неизвестных источников.

## Структура

- lib/main.dart - всё приложение (модели, БД SQLite, экраны).
- .github/workflows/build.yml - сборка APK в облаке.
- pubspec.yaml - зависимости.

Примечание: app-debug.apk подписан отладочным ключом. Для публикации
в магазинах потребуется release-подпись.

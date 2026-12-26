import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/api/api_error.dart';
import '../../core/models/models.dart';
import '../../core/state/plugin_state.dart';
import '../../core/state/log_state.dart';
import '../../core/state/books_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/external_links.dart';
import '../../core/utils/application_time_zone.dart';
import '../../core/utils/locale.dart';
import '../../core/utils/log_messages.dart';
import '../../shared/app_scope.dart';
import '../../shared/cards/book_card.dart';
import '../../shared/cards/bookshelf_list_tile.dart' show bookPrimaryCredit;
import '../../shared/common/common_widgets.dart';
import '../../shared/dialogs/dialog_label.dart';
import '../../shared/dialogs/unverified_plugin_dialog.dart';
import 'libraries/fnos_folder_auth_dialog.dart';

part 'libraries/admin_libraries_page.dart';
part 'libraries/library_folder_picker.dart';
part 'libraries/library_scraper_config.dart';
part 'libraries/library_editor_dialog.dart';
part 'libraries/source_library_books_dialog.dart';
part 'logs_page.dart';
part 'plugin_logs_page.dart';
part 'plugins_page.dart';
part 'plugin_configuration_dialog.dart';
part 'log_presentation.dart';
part 'plugin_cards.dart';

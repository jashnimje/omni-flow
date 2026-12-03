import 'package:args/command_runner.dart';

/// A CLI verb that names every core API command it can send, so the runner
/// can list which verb sends what and a test can hold the app's commands
/// to the CLI's.
abstract interface class ApiVerb {
  Iterable<String> get apiCommands;
}

/// An [ApiVerb] that sends one [apiCommand].
mixin SendsApiCommand on Command<int> implements ApiVerb {
  String get apiCommand;

  @override
  Iterable<String> get apiCommands => [apiCommand];
}

/// Every verb under [commands] that runs on its own, keyed by its words
/// after `omni` ("device invoke"). An alias is listed once, under its name,
/// and the `help` the args package adds is left out.
Map<String, Command<int>> leafVerbs(
  Map<String, Command<int>> commands, [
  String prefix = '',
]) {
  final leaves = <String, Command<int>>{};
  for (final command in commands.values.toSet()) {
    if (command.name == 'help') continue;
    final words = '$prefix${command.name}';
    if (command is ApiVerb || command.subcommands.isEmpty) {
      leaves[words] = command;
    }
    if (command.subcommands.isNotEmpty) {
      leaves.addAll(leafVerbs(command.subcommands, '$words '));
    }
  }
  return leaves;
}

/// The core API commands each verb under [commands] sends, keyed by its
/// words. A verb that is not an [ApiVerb] is left out.
Map<String, Set<String>> verbCommandsOf(Map<String, Command<int>> commands) => {
  for (final MapEntry(:key, :value) in leafVerbs(commands).entries)
    if (value case final ApiVerb verb) key: verb.apiCommands.toSet(),
};

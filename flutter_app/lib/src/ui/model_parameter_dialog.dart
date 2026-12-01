import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../app/controller.dart';
import '../app/strings.dart';
import '../rust/api/core.dart' show GrammarModelItemDto;
import '../rust/api/types.dart' show PackageSchemaDto;
import 'widgets.dart';

Future<void> showModelParameterDialog(
  BuildContext context,
  AppController controller, {
  required String packageKey,
  required PackageSchemaDto schema,
  required GrammarModelItemDto model,
}) {
  final saved = controller.modelParametersForSchema(
    packageKey,
    schema.id,
    model.id,
  );
  final draft = Map.of(saved);
  final parameters = model.parameters ?? const [];
  final schemaName = schema.name.isEmpty ? schema.id : schema.name;
  final translators = schema.translators;
  final requirements = {
    for (final p in parameters)
      p.key: switch (p.key) {
        'max_sentences' || 'sentence_cutoff_percent' || 'max_homophones' => (
          translators?.contains('script_translator'),
          '脚本翻译器',
        ),
        'max_homographs' => (
          translators?.contains('table_translator'),
          '码表翻译器',
        ),
        'contextual_suggestions' => (
          translators?.any(
            (t) => t == 'script_translator' || t == 'table_translator',
          ),
          '脚本或码表翻译器',
        ),
        _ => null,
      },
  };
  bool supported(String key) => requirements[key]?.$1 != false;
  String description(String key, String text) => switch (requirements[key]) {
    (false, final kind) => '$text 当前方案未使用$kind，此项不可调。',
    (null, final kind) => '$text 仅在方案使用$kind时生效。',
    _ => text,
  };
  final canEdit = model.installed && parameters.any((p) => supported(p.key));
  var saving = false;
  String? failure;

  return showFDialog<void>(
    context: context,
    builder: (_, _, animation) => StatefulBuilder(
      builder: (context, update) {
        final editable = canEdit && !saving;
        return PopScope(
          canPop: !saving,
          child: AppDialog(
            title: '${model.shortName}参数',
            animation: animation,
            actions: [
              if (canEdit)
                ActionButton(
                  '恢复默认',
                  onPress: editable && draft.keys.any(supported)
                      ? () => update(() {
                          draft.removeWhere((key, _) => supported(key));
                          failure = null;
                        })
                      : null,
                ),
              ActionButton(
                canEdit ? AppStrings.cancel : AppStrings.close,
                onPress: saving ? null : () => Navigator.pop(context),
              ),
              if (canEdit)
                ListenableBuilder(
                  listenable: controller,
                  builder: (_, _) => ActionButton(
                    saving ? '正在保存…' : '保存',
                    primary: true,
                    loading: saving,
                    onPress:
                        controller.busy || !editable || mapEquals(saved, draft)
                        ? null
                        : () async {
                            update(() {
                              saving = true;
                              failure = null;
                            });
                            final ok = await controller
                                .setSchemaModelParameters(
                                  packageKey,
                                  schema.id,
                                  model.id,
                                  Map.of(draft),
                                );
                            if (!context.mounted) return;
                            if (ok) {
                              Navigator.pop(context);
                            } else {
                              update(() {
                                saving = false;
                                failure =
                                    controller.wanxiangGrammarError ??
                                    '保存失败，请重试。';
                              });
                            }
                          },
                  ),
                ),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Text('输入方案 · $schemaName'),
                if (!model.installed) const Text('模型尚未下载。请先在「语法模型」中下载，再修改参数。'),
                if (AppController.rerankerModelIds.contains(model.id))
                  const Text('水杉比较 Rime 脚本翻译器生成的整句。精确命中的词条保留首选。')
                else
                  const Text('搭配长度和搭配分数适用于读取 Rime 语法模型的组词组件。'),
                const Text('未调整的参数沿用输入方案或模型的默认设置。'),
                for (final p in parameters)
                  if (p.key == 'contextual_suggestions')
                    SwitchSetting(
                      p.label,
                      value: (draft[p.key] ?? p.defaultValue) == 1,
                      hint: description(p.key, p.description),
                      onChanged: editable && supported(p.key)
                          ? (on) => update(() => draft[p.key] = on ? 1 : 0)
                          : null,
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 4,
                      children: [
                        SliderSetting(
                          key: ValueKey('model-parameter-${p.key}'),
                          label: p.label,
                          value: (draft[p.key] ?? p.defaultValue).toDouble(),
                          min: p.min.toDouble(),
                          max: p.max.toDouble(),
                          divisions: p.max - p.min,
                          unit: p.key == 'sentence_cutoff_percent' ? '%' : '',
                          onChanged: editable && supported(p.key)
                              ? (n) => update(() => draft[p.key] = n.round())
                              : null,
                        ),
                        Text(
                          '${description(p.key, p.description)}（${p.min}–${p.max}，'
                          '${p.key == 'max_sentences' ? '默认最大' : '参考值'} ${p.defaultValue}）',
                          style: context.theme.typography.body.xs.copyWith(
                            color: context.theme.colors.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                if (failure != null) ErrorMessage(failure!),
              ],
            ),
          ),
        );
      },
    ),
  );
}

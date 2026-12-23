import 'package:flutter/material.dart';

import '../models/analysis_models.dart';

class AnalysisSettingsSheet extends StatefulWidget {
  const AnalysisSettingsSheet({
    super.key,
    required this.initialConfig,
    required this.onSave,
  });

  final AnalysisConfig initialConfig;
  final Future<void> Function(AnalysisConfig config) onSave;

  @override
  State<AnalysisSettingsSheet> createState() => _AnalysisSettingsSheetState();
}

class _AnalysisSettingsSheetState extends State<AnalysisSettingsSheet> {
  late int _maiaElo;
  late double _coveragePercent;
  late int _stockfishDepth;

  static const _quickElos = [600, 900, 1200, 1500, 1800, 2200, 2600];

  @override
  void initState() {
    super.initState();
    _maiaElo = widget.initialConfig.maiaElo;
    _coveragePercent = widget.initialConfig.coveragePercent;
    _stockfishDepth = widget.initialConfig.stockfishDepth;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Configuración de análisis',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF1B78D0).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFF1B78D0).withValues(alpha: 0.45),
                  ),
                ),
                child: const Text(
                  'Se marca como error toda jugada fuera del porcentaje elegido de Maia si alguna jugada propuesta por Maia dentro de ese porcentaje la supera en Stockfish 19 por más de 1 peón (> 100cp), salvo que la jugada realizada evalúe más de +3.00 (sin penalizar el tiempo).',
                  style: TextStyle(fontSize: 12.5, height: 1.35),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Nivel de Maia (600 – 2600)',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    'Maia $_maiaElo',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF5CAEFF),
                    ),
                  ),
                ],
              ),
              Slider(
                value: _maiaElo.toDouble(),
                min: 600,
                max: 2600,
                divisions: 20,
                label: '$_maiaElo',
                onChanged: (v) => setState(() => _maiaElo = v.round()),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _quickElos
                    .map(
                      (elo) => ChoiceChip(
                        label: Text('$elo'),
                        selected: _maiaElo == elo,
                        onSelected: (_) => setState(() => _maiaElo = elo),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Porcentaje de jugadas esperadas (Maia)',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text(
                    '${_coveragePercent.round()}%',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF5CAEFF),
                    ),
                  ),
                ],
              ),
              Slider(
                value: _coveragePercent,
                min: 10,
                max: 99,
                divisions: 89,
                label: '${_coveragePercent.round()}%',
                onChanged: (v) =>
                    setState(() => _coveragePercent = v.roundToDouble()),
              ),
              Text(
                'Maia ordena las jugadas legales de mayor a menor probabilidad y toma las necesarias hasta cubrir el ${_coveragePercent.round()}%.',
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Profundidad Stockfish 19',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    'Depth $_stockfishDepth',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF5CAEFF),
                    ),
                  ),
                ],
              ),
              Slider(
                value: _stockfishDepth.toDouble(),
                min: 8,
                max: 16,
                divisions: 8,
                label: 'Depth $_stockfishDepth',
                onChanged: (v) => setState(() => _stockfishDepth = v.round()),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () async {
                  final navigator = Navigator.of(context);
                  await widget.onSave(
                    AnalysisConfig(
                      maiaElo: _maiaElo,
                      coveragePercent: _coveragePercent,
                      stockfishDepth: _stockfishDepth,
                    ),
                  );
                  navigator.pop();
                },
                child: const Text('Guardar configuración'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

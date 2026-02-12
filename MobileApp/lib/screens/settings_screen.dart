import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/mqtt_service.dart';

class SettingsScreen extends StatefulWidget {
  final int userId;
  final double currentTargetTemp;
  final double currentCupWeight;
  final bool isCupDetected;
  final double currentSensorWeight;
  final Function(double, double) onSave;

  const SettingsScreen({
    super.key,
    required this.userId,
    required this.currentTargetTemp,
    required this.currentCupWeight,
    required this.isCupDetected,
    required this.currentSensorWeight,
    required this.onSave,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late double targetTemp;
  late double cupWeight;

  @override
  void initState() {
    super.initState();
    targetTemp = widget.currentTargetTemp;
    cupWeight = widget.currentCupWeight;
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    try {
      final response = await MqttService().getPreferences(widget.userId);
      if (response['success'] == true && mounted) {
        final prefs = response['preferences'] as Map<String, dynamic>;
        setState(() {
          targetTemp = (prefs['target_temp'] as num?)?.toDouble() ?? targetTemp;
          cupWeight = (prefs['cup_weight'] as num?)?.toDouble() ?? cupWeight;
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFFFFFBF5),
              const Color(0xFFFFEED9),
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              _buildAppBar(),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildTargetTempCard(),
                      const SizedBox(height: 20),
                      _buildCupWeightCard(),
                      const SizedBox(height: 40),
                      _buildSaveButton(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAppBar() {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.08),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: IconButton(
              icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF6B4423)),
              onPressed: () => Navigator.pop(context),
            ),
          ),
          const SizedBox(width: 16),
          ShaderMask(
            shaderCallback: (bounds) => LinearGradient(
              colors: [const Color(0xFF66BB6A), const Color(0xFF81C784)],
            ).createShader(bounds),
            child: Text(
              'Settings',
              style: GoogleFonts.poppins(fontSize: 26, fontWeight: FontWeight.w800, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTargetTempCard() {
    return Card(
      elevation: 6,
      shadowColor: Colors.black.withOpacity(0.1),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [const Color(0xFF66BB6A), const Color(0xFF81C784)]),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.thermostat_rounded, color: Colors.white, size: 22),
              ),
              const SizedBox(width: 14),
              Text('Target Temperature', style: GoogleFonts.poppins(fontSize: 19, fontWeight: FontWeight.w700, color: const Color(0xFF6B4423))),
            ]),
            const SizedBox(height: 28),
            Row(children: [
              Expanded(child: _buildTempButton('Cold', 20, [const Color(0xFF264653), const Color(0xFF2A9D8F)])),
              const SizedBox(width: 14),
              Expanded(child: _buildTempButton('Warm', 50, [const Color(0xFFE9C46A), const Color(0xFF81C784)])),
              const SizedBox(width: 14),
              Expanded(child: _buildTempButton('Hot', 65, [const Color(0xFFE76F51), const Color(0xFF66BB6A)])),
            ]),
            const SizedBox(height: 28),
            ShaderMask(
              shaderCallback: (bounds) => LinearGradient(
                colors: [const Color(0xFF66BB6A), const Color(0xFF81C784)],
              ).createShader(bounds),
              child: Text(
                '${targetTemp.toStringAsFixed(1)}\u00B0C',
                style: GoogleFonts.poppins(fontSize: 40, fontWeight: FontWeight.w900, color: Colors.white),
              ),
            ),
            const SizedBox(height: 8),
            SliderTheme(
              data: SliderThemeData(
                trackHeight: 6,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 12),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 24),
              ),
              child: Slider(
                value: targetTemp,
                min: 20,
                max: 100,
                activeColor: const Color(0xFF66BB6A),
                inactiveColor: const Color(0xFF66BB6A).withOpacity(0.2),
                onChanged: (value) => setState(() => targetTemp = value),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCupWeightCard() {
    return Card(
      elevation: 6,
      shadowColor: Colors.black.withOpacity(0.1),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [const Color(0xFF66BB6A), const Color(0xFF81C784)]),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.scale_rounded, color: Colors.white, size: 22),
              ),
              const SizedBox(width: 14),
              Text('Cup Weight', style: GoogleFonts.poppins(fontSize: 19, fontWeight: FontWeight.w700, color: const Color(0xFF6B4423))),
            ]),
            const SizedBox(height: 16),
            Text(
              'Current: ${cupWeight.toStringAsFixed(0)}g',
              style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w600, color: const Color(0xFF6B4423)),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: widget.isCupDetected
                    ? () {
                        setState(() { cupWeight = widget.currentSensorWeight; });
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Row(children: [
                              const Icon(Icons.check_circle, color: Colors.white),
                              const SizedBox(width: 12),
                              Text('Cup weight set to ${cupWeight.toStringAsFixed(0)}g', style: GoogleFonts.poppins(fontWeight: FontWeight.w600)),
                            ]),
                            backgroundColor: const Color(0xFF2A9D8F),
                            behavior: SnackBarBehavior.floating,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                            margin: const EdgeInsets.all(20),
                          ),
                        );
                      }
                    : null,
                icon: const Icon(Icons.scale_rounded),
                label: Text(
                  widget.isCupDetected ? 'Calibrate Weight' : 'Place cup to calibrate',
                  style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSaveButton() {
    return Container(
      width: double.infinity,
      height: 60,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF66BB6A).withOpacity(0.4),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ElevatedButton(
        onPressed: () async {
          widget.onSave(targetTemp, cupWeight);
          Navigator.pop(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Row(children: [
                const Icon(Icons.check_circle, color: Colors.white),
                const SizedBox(width: 12),
                Text('Settings saved successfully!', style: GoogleFonts.poppins(fontWeight: FontWeight.w600)),
              ]),
              backgroundColor: const Color(0xFF2A9D8F),
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              margin: const EdgeInsets.all(20),
            ),
          );
          try {
            await MqttService().savePreferences(widget.userId, targetTemp, cupWeight, 'C');
          } catch (_) {}
        },
        style: ElevatedButton.styleFrom(
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        ),
        child: Text('Save Settings', style: GoogleFonts.poppins(fontSize: 19, fontWeight: FontWeight.w700)),
      ),
    );
  }

  Widget _buildTempButton(String label, double temp, List<Color> gradientColors) {
    final isSelected = (targetTemp - temp).abs() < 1.0;
    return GestureDetector(
      onTap: () => setState(() => targetTemp = temp),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: gradientColors),
          borderRadius: BorderRadius.circular(16),
          border: isSelected ? Border.all(color: Colors.white, width: 3.5) : null,
          boxShadow: isSelected
              ? [BoxShadow(color: gradientColors[0].withOpacity(0.5), blurRadius: 16, offset: const Offset(0, 6))]
              : [],
        ),
        child: Column(children: [
          Text(label, style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white)),
          const SizedBox(height: 6),
          Text('${temp.toInt()}\u00B0C', style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white.withOpacity(0.85))),
        ]),
      ),
    );
  }
}

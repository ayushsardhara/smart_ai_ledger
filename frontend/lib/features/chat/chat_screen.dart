import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../models/chat_message.dart';
import '../../models/party.dart';
import '../auth/auth_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../party_detail/party_detail_screen.dart';
import '../../core/network/api_client.dart';
import 'chat_provider.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({Key? key}) : super(key: key);

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  final AudioRecorder _audioRecorder = AudioRecorder();
  bool _isRecording = false;
  bool _isTranscribing = false;

  final List<String> _suggestions = [
    "How much does Ravi owe?",
    "Show overdue loans",
    "Who owes me the most?",
    "Interest earned this year",
    "Show active loans above ₹50,000",
  ];

  @override
  void initState() {
    super.initState();
    _messageController.addListener(_onTextChanged);
  }

  void _onTextChanged() {
    setState(() {});
  }

  @override
  void dispose() {
    _messageController.removeListener(_onTextChanged);
    _messageController.dispose();
    _scrollController.dispose();
    _audioRecorder.dispose();
    super.dispose();
  }

  Future<void> _startRecording() async {
    try {
      if (await _audioRecorder.hasPermission()) {
        final tempDir = await getTemporaryDirectory();
        final path = '${tempDir.path}/temp_record_${DateTime.now().millisecondsSinceEpoch}.m4a';
        
        await _audioRecorder.start(
          const RecordConfig(
            encoder: AudioEncoder.aacLc,
            sampleRate: 44100,
            bitRate: 128000,
          ),
          path: path,
        );
        
        setState(() {
          _isRecording = true;
        });
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Microphone permission denied. Please enable it in settings."),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } catch (e) {
      debugPrint("Error starting recording: $e");
    }
  }

  Future<void> _stopRecording() async {
    if (!_isRecording) return;
    
    try {
      final path = await _audioRecorder.stop();
      setState(() {
        _isRecording = false;
      });

      if (path != null) {
        _transcribeAndProcess(path);
      }
    } catch (e) {
      debugPrint("Error stopping recording: $e");
      setState(() {
        _isRecording = false;
      });
    }
  }

  Future<void> _transcribeAndProcess(String path) async {
    setState(() {
      _isTranscribing = true;
    });

    try {
      final client = ref.read(apiClientProvider);
      final transcript = await client.uploadAudioFile(path);
      
      if (transcript.isNotEmpty) {
        _messageController.text = transcript;
        _sendMessage();
      }
    } catch (e) {
      debugPrint("Error transcribing: $e");
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("Transcription failed: $e"),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      setState(() {
        _isTranscribing = false;
      });
      // Clean up temp file
      try {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (e) {
        debugPrint("Error cleaning up audio file: $e");
      }
    }
  }

  void _sendMessage() {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;
    
    _messageController.clear();
    ref.read(chatNotifierProvider.notifier).sendMessage(text).then((_) {
      _scrollToBottom();
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final chatState = ref.watch(chatNotifierProvider);
    final currencyFormatter = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 0);

    return Scaffold(
      backgroundColor: AppTheme.darkBg,
      appBar: AppBar(
        title: Column(
          children: [
            Text("Ledger AI Assistant", style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18)),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: AppTheme.receivableColor),
                ),
                const SizedBox(width: 6),
                Text("AI Engine Online", style: GoogleFonts.outfit(fontSize: 10, color: AppTheme.textSecondary)),
              ],
            )
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline, color: AppTheme.textSecondary),
            onPressed: () => ref.read(chatNotifierProvider.notifier).clearChat(),
            tooltip: "Clear Chat History",
          )
        ],
      ),
      body: Column(
        children: [
          // Chat messages list
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              itemCount: chatState.messages.length,
              itemBuilder: (context, index) {
                final message = chatState.messages[index];
                return _buildChatBubble(message, currencyFormatter);
              },
            ),
          ),
          
          // Typing loader animation
          if (chatState.isLoading) ...[
            Padding(
              padding: const EdgeInsets.only(left: 20, bottom: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    Text("AI is computing response", style: GoogleFonts.outfit(color: AppTheme.textSecondary, fontSize: 11)),
                    const SizedBox(width: 8),
                    const SpinKitThreeBounce(color: AppTheme.accentCyan, size: 12),
                  ],
                ),
              ),
            )
          ],
          
          // Horizontal prompt suggestions row
          _buildSuggestionsRow(),
          
          // Input Panel
          _buildInputPanel(),
        ],
      ),
    );
  }

  Widget _buildSuggestionsRow() {
    return Container(
      height: 38,
      margin: const EdgeInsets.only(bottom: 8, top: 4),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _suggestions.length,
        itemBuilder: (context, index) {
          final text = _suggestions[index];
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ActionChip(
              backgroundColor: AppTheme.darkCard,
              side: BorderSide(color: Colors.white.withOpacity(0.04)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
              label: Text(
                text,
                style: GoogleFonts.outfit(
                  fontSize: 11, 
                  color: AppTheme.accentTeal,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onPressed: () {
                _messageController.text = text;
                _sendMessage();
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildChatBubble(ChatMessage msg, NumberFormat formatter) {
    final isUser = msg.isUser;
    
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
            decoration: BoxDecoration(
              gradient: isUser 
                  ? const LinearGradient(
                      colors: [
                        Color(0xFF134E5E),
                        Color(0xFF71B280),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    )
                  : const LinearGradient(
                      colors: [
                        Color(0xFF1F1C2C),
                        Color(0xFF928DAB),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(16),
                topRight: const Radius.circular(16),
                bottomLeft: Radius.circular(isUser ? 16 : 4),
                bottomRight: Radius.circular(isUser ? 4 : 16),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.12),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                )
              ],
              border: Border.all(
                color: isUser 
                    ? AppTheme.receivableColor.withOpacity(0.3) 
                    : Colors.white.withOpacity(0.06),
                width: 1.0,
              ),
            ),
            child: Text(
              msg.message,
              style: GoogleFonts.outfit(
                color: Colors.white,
                fontSize: 14,
                height: 1.3,
              ),
            ),
          ),
          
          // Embedded transaction/party action cards
          if (!isUser && msg.transactionData != null) ...[
            _buildResponseCard(msg, formatter),
          ],
          
          // Timestamp
          Padding(
            padding: const EdgeInsets.only(left: 6, right: 6, bottom: 8),
            child: Text(
              DateFormat('hh:mm a').format(msg.timestamp),
              style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
            ),
          )
        ],
      ),
    );
  }

  Widget _buildResponseCard(ChatMessage msg, NumberFormat formatter) {
    final tx = msg.transactionData!;
    final name = tx['person'] ?? 'Unknown Party';
    final amount = (tx['amount'] ?? 0.0).toDouble();
    final type = tx['type'] ?? tx['transaction_type'] ?? 'lent';
    final rate = (tx['interest_rate'] ?? 0.0).toDouble();
    final isLent = type == 'lent';
    final status = tx['status'] ?? 'pending';
    
    final accent = isLent ? AppTheme.receivableColor : AppTheme.payableColor;

    return Container(
      width: 250,
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: status == 'rejected'
              ? Colors.redAccent.withOpacity(0.2)
              : status == 'accepted'
                  ? AppTheme.receivableColor.withOpacity(0.4)
                  : accent.withOpacity(0.3),
          width: 1.5,
        ),
        boxShadow: status == 'accepted'
            ? AppTheme.getGlowShadow(AppTheme.receivableColor, opacity: 0.05)
            : status == 'rejected'
                ? []
                : AppTheme.getGlowShadow(accent, opacity: 0.05),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                isLent ? "MONEY LENT" : "MONEY BORROWED",
                style: GoogleFonts.outfit(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: accent,
                  letterSpacing: 0.8,
                ),
              ),
              if (status == 'accepted')
                const Icon(Icons.check_circle, color: AppTheme.receivableColor, size: 16)
              else if (status == 'rejected')
                const Icon(Icons.cancel, color: Colors.redAccent, size: 16)
              else
                Icon(Icons.pending_actions, color: AppTheme.interestColor, size: 16),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            name,
            style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 4),
          Text(
            formatter.format(amount),
            style: GoogleFonts.outfit(
              fontSize: 20, 
              fontWeight: FontWeight.w900, 
              color: status == 'rejected' ? AppTheme.textSecondary : accent,
              decoration: status == 'rejected' ? TextDecoration.lineThrough : null,
            ),
          ),
          const SizedBox(height: 8),
          const Divider(color: Color(0xFF1E293B), height: 1),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text("Interest Parameter:", style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
              Text(
                rate > 0 ? "$rate% Monthly" : "Interest-Free",
                style: GoogleFonts.outfit(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (status == 'pending') ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      final userId = ref.read(authServiceProvider).currentUserId ?? "anonymous_user";
                      ref.read(chatNotifierProvider.notifier).rejectTransaction(userId, msg.id);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text("Transaction entry rejected / cancelled"),
                          backgroundColor: Colors.redAccent,
                          duration: Duration(seconds: 2),
                        ),
                      );
                    },
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Colors.redAccent, width: 1),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                    child: Text(
                      "REJECT",
                      style: GoogleFonts.outfit(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Colors.redAccent,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () {
                      ref.read(chatNotifierProvider.notifier).confirmTransaction(msg.id).then((_) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text("Transaction entry confirmed!"),
                            backgroundColor: AppTheme.receivableColor,
                            duration: Duration(seconds: 2),
                          ),
                        );
                      }).catchError((err) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(err.toString().replaceAll("Exception: ", "").replaceAll("StateError: ", "").replaceAll("ArgumentError: ", "")),
                            backgroundColor: Colors.redAccent,
                            duration: const Duration(seconds: 4),
                          ),
                        );
                      });
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.receivableColor,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                    child: Text(
                      "ACCEPT",
                      style: GoogleFonts.outfit(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Colors.black,
                      ),
                    ),
                  ),
                ),
              ],
            )
          ] else if (status == 'accepted') ...[
            SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                onPressed: () {
                  final partiesAsync = ref.read(partiesStreamProvider);
                  partiesAsync.whenData((list) {
                    final p = list.firstWhere(
                      (p) => p.name.trim().toLowerCase() == name.trim().toLowerCase(),
                      orElse: () => Party(
                        id: '', 
                        name: name, 
                        phone: '', 
                        currentBalance: isLent ? amount : -amount, 
                        totalInterestEarned: 0, 
                        lastTransactionAt: DateTime.now(), 
                        createdAt: DateTime.now(),
                      ),
                    );
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (context) => PartyDetailScreen(party: p)),
                    );
                  });
                },
                icon: Icon(Icons.arrow_forward_rounded, size: 14, color: accent),
                label: Text(
                  "OPEN CUSTOMER LEDGER",
                  style: GoogleFonts.outfit(
                    fontSize: 10, 
                    fontWeight: FontWeight.bold, 
                    color: accent,
                  ),
                ),
                style: TextButton.styleFrom(
                  backgroundColor: accent.withOpacity(0.08),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                ),
              ),
            ),
          ] else ...[
            Center(
              child: Text(
                "TRANSACTION CANCELLED",
                style: GoogleFonts.outfit(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInputPanel() {
    final showSend = _messageController.text.trim().isNotEmpty;
    
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        border: Border(top: BorderSide(color: Colors.white.withOpacity(0.05))),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                height: 48,
                decoration: BoxDecoration(
                  color: _isRecording 
                      ? Colors.redAccent.withOpacity(0.15) 
                      : const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: _isRecording 
                        ? Colors.redAccent.withOpacity(0.5) 
                        : Colors.transparent,
                    width: 1.5,
                  ),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 16),
                    if (_isRecording) ...[
                      const SpinKitDoubleBounce(color: Colors.redAccent, size: 16),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          "Recording audio... Release to transcribe",
                          style: GoogleFonts.outfit(
                            color: Colors.redAccent,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ] else if (_isTranscribing) ...[
                      const SpinKitThreeBounce(color: AppTheme.accentCyan, size: 14),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          "Transcribing audio...",
                          style: GoogleFonts.outfit(
                            color: AppTheme.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ] else ...[
                      Expanded(
                        child: TextField(
                          controller: _messageController,
                          style: const TextStyle(color: Colors.white),
                          decoration: const InputDecoration(
                            hintText: "Type in Hinglish, Hindi, or Gujarati...",
                            hintStyle: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                            fillColor: Colors.transparent,
                            filled: true,
                            border: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(vertical: 10),
                          ),
                          onSubmitted: (_) => _sendMessage(),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            _buildActionButton(showSend),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButton(bool showSend) {
    if (showSend) {
      return CircleAvatar(
        backgroundColor: AppTheme.accentTeal,
        radius: 22,
        child: IconButton(
          icon: const Icon(Icons.send, color: Colors.black, size: 20),
          onPressed: _sendMessage,
        ),
      );
    }

    return GestureDetector(
      onLongPressStart: (_) {
        Feedback.forLongPress(context);
        _startRecording();
      },
      onLongPressEnd: (_) {
        _stopRecording();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _isRecording ? Colors.redAccent : AppTheme.accentCyan,
          boxShadow: _isRecording
              ? [
                  BoxShadow(
                    color: Colors.redAccent.withOpacity(0.5),
                    blurRadius: 12,
                    spreadRadius: 2,
                  )
                ]
              : [],
        ),
        child: Icon(
          _isRecording ? Icons.mic : Icons.mic_none,
          color: Colors.black,
          size: 22,
        ),
      ),
    );
  }
}

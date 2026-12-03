import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ZyntraSellerConversationPage extends StatefulWidget {
  const ZyntraSellerConversationPage({
    super.key,
    required this.sellerUserId,
    required this.buyerUserId,
    required this.buyerName,
    required this.buyerEmail,
    required this.orderId,
    required this.orderReference,
  });

  final int sellerUserId;
  final int buyerUserId;
  final String buyerName;
  final String buyerEmail;
  final int orderId;
  final String orderReference;

  @override
  State<ZyntraSellerConversationPage> createState() => _ZyntraSellerConversationPageState();
}

class _ZyntraSellerConversationPageState extends State<ZyntraSellerConversationPage> {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  Timer? _pollTimer;

  int? _conversationId;
  List<_SellerConversationMessage> _messages = const <_SellerConversationMessage>[];
  bool _loading = true;
  bool _sending = false;
  bool _refreshing = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    unawaited(_initializeConversation());
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_conversationId == null || _refreshing || _sending) {
        return;
      }
      unawaited(_reloadMessages(silent: true));
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _initializeConversation() async {
    setState(() {
      _loading = true;
      _errorText = null;
    });

    try {
      final conversationId = await _ensureConversation();
      final messages = await _fetchMessages(conversationId);
      if (!mounted) {
        return;
      }

      setState(() {
        _conversationId = conversationId;
        _messages = messages;
        _loading = false;
      });

      _scheduleScrollToBottom(animated: false);
      unawaited(_markMessagesRead(conversationId));
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _errorText = error.message.isEmpty ? 'Unable to load this conversation right now.' : error.message;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _errorText = 'Unable to load this conversation right now.';
      });
    }
  }

  Future<int> _ensureConversation() async {
    final client = Supabase.instance.client;
    final rows = _mapRows(
      await client
          .from('conversations')
          .select('conversation_id, buyer_id, seller_id, order_id')
          .eq('buyer_id', widget.buyerUserId)
          .eq('seller_id', widget.sellerUserId)
          .order('conversation_id', ascending: true)
          .limit(1),
    );

    if (rows.isNotEmpty) {
      return _asInt(rows.first['conversation_id']);
    }

    try {
      final inserted = Map<String, dynamic>.from(
        await client
            .from('conversations')
            .insert({
              'buyer_id': widget.buyerUserId,
              'seller_id': widget.sellerUserId,
              'order_id': widget.orderId,
            })
            .select('conversation_id')
            .single(),
      );
      return _asInt(inserted['conversation_id']);
    } on PostgrestException catch (error) {
      if ((error.code ?? '').trim() != '23505') {
        rethrow;
      }

      final existingRows = _mapRows(
        await client
            .from('conversations')
            .select('conversation_id, buyer_id, seller_id, order_id')
            .eq('buyer_id', widget.buyerUserId)
            .eq('seller_id', widget.sellerUserId)
            .order('conversation_id', ascending: true)
            .limit(1),
      );
      if (existingRows.isNotEmpty) {
        return _asInt(existingRows.first['conversation_id']);
      }
      rethrow;
    }
  }

  Future<List<_SellerConversationMessage>> _fetchMessages(int conversationId) async {
    final rows = _mapRows(
      await Supabase.instance.client
          .from('conversation_messages')
          .select('message_id, conversation_id, sender_id, message_text, is_read, read_at, created_at')
          .eq('conversation_id', conversationId)
          .order('message_id', ascending: true),
    );
    return rows.map(_SellerConversationMessage.fromMap).toList();
  }

  Future<void> _reloadMessages({bool silent = false}) async {
    final conversationId = _conversationId;
    if (conversationId == null || _refreshing) {
      return;
    }

    _refreshing = true;
    try {
      final messages = await _fetchMessages(conversationId);
      if (!mounted) {
        return;
      }

      final previousCount = _messages.length;
      setState(() {
        _messages = messages;
        if (!silent) {
          _errorText = null;
        }
      });

      if (messages.length != previousCount) {
        _scheduleScrollToBottom(animated: true);
      }
      unawaited(_markMessagesRead(conversationId));
    } catch (_) {
      if (!mounted || silent) {
        return;
      }
      setState(() {
        _errorText = 'Unable to refresh messages right now.';
      });
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _markMessagesRead(int conversationId) async {
    try {
      await Supabase.instance.client
          .from('conversation_messages')
          .update({'is_read': 1, 'read_at': DateTime.now().toIso8601String()})
          .eq('conversation_id', conversationId)
          .neq('sender_id', widget.sellerUserId)
          .eq('is_read', 0);
    } catch (_) {
      return;
    }
  }

  void _showChatNotice(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null || !messenger.mounted) {
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (_sending) {
      return;
    }

    if (text.isEmpty) {
      _showChatNotice('Type a message before sending.');
      return;
    }

    var conversationId = _conversationId;
    if (conversationId == null) {
      try {
        conversationId = await _ensureConversation();
        if (!mounted) {
          return;
        }
        setState(() {
          _conversationId = conversationId;
          _errorText = null;
        });
      } on PostgrestException catch (error) {
        if (!mounted) {
          return;
        }
        final message = error.message.isEmpty ? 'Unable to open this conversation right now.' : error.message;
        setState(() {
          _errorText = message;
        });
        _showChatNotice(message);
        return;
      } catch (_) {
        if (!mounted) {
          return;
        }
        const message = 'Unable to open this conversation right now.';
        setState(() {
          _errorText = message;
        });
        _showChatNotice(message);
        return;
      }
    }

    FocusScope.of(context).unfocus();
    _messageController.clear();
    setState(() {
      _sending = true;
      _errorText = null;
    });

    try {
      final inserted = Map<String, dynamic>.from(
        await Supabase.instance.client
            .from('conversation_messages')
            .insert({
              'conversation_id': conversationId,
              'sender_id': widget.sellerUserId,
              'message_text': text,
            })
            .select('message_id, conversation_id, sender_id, message_text, is_read, read_at, created_at')
            .single(),
      );

      await Supabase.instance.client
          .from('conversations')
          .update({'updated_at': DateTime.now().toIso8601String()})
          .eq('conversation_id', conversationId);

      if (!mounted) {
        return;
      }

      setState(() {
        _messages = <_SellerConversationMessage>[
          ..._messages,
          _SellerConversationMessage.fromMap(inserted),
        ];
        _sending = false;
      });
      _scheduleScrollToBottom(animated: true);
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      _messageController.text = text;
      final message = error.message.isEmpty ? 'Unable to send your message right now.' : error.message;
      setState(() {
        _sending = false;
        _errorText = message;
      });
      _showChatNotice(message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      _messageController.text = text;
      setState(() {
        _sending = false;
        _errorText = 'Unable to send your message right now.';
      });
      _showChatNotice('Unable to send your message right now.');
    }
  }

  void _scheduleScrollToBottom({required bool animated}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      final offset = _scrollController.position.maxScrollExtent;
      if (animated) {
        _scrollController.animateTo(
          offset,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
        return;
      }
      _scrollController.jumpTo(offset);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F8FC),
      appBar: AppBar(title: Text('Chat with ${widget.buyerName}')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: const [BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10))],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.buyerName, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text('Order #${widget.orderReference}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                    if (widget.buyerEmail.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(widget.buyerEmail, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF475569))),
                    ],
                  ],
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : Column(
                      children: [
                        if (_errorText case final error?)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                            child: _SellerNoticeCard(message: error),
                          ),
                        Expanded(
                          child: RefreshIndicator(
                            onRefresh: () => _reloadMessages(silent: false),
                            child: ListView.builder(
                              controller: _scrollController,
                              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                              itemCount: _messages.isEmpty ? 1 : _messages.length,
                              itemBuilder: (context, index) {
                                if (_messages.isEmpty) {
                                  return const Padding(
                                    padding: EdgeInsets.only(top: 80),
                                    child: _SellerEmptyCard(
                                      icon: Icons.chat_bubble_outline_rounded,
                                      title: 'No messages yet',
                                      subtitle: 'Start the conversation about this order.',
                                    ),
                                  );
                                }
                                final message = _messages[index];
                                return Padding(
                                  padding: EdgeInsets.only(bottom: index == _messages.length - 1 ? 0 : 12),
                                  child: _SellerConversationBubble(
                                    message: message,
                                    isCurrentUser: message.senderId == widget.sellerUserId,
                                    counterpartLabel: widget.buyerName,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            boxShadow: [BoxShadow(color: Color(0x120F172A), blurRadius: 14, offset: Offset(0, -6))],
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _messageController,
                                  textCapitalization: TextCapitalization.sentences,
                                  textInputAction: TextInputAction.send,
                                  minLines: 1,
                                  maxLines: 4,
                                  decoration: InputDecoration(
                                    hintText: 'Type your message',
                                    filled: true,
                                    fillColor: const Color(0xFFF8FAFC),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(18),
                                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(18),
                                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(18),
                                      borderSide: const BorderSide(color: Color(0xFF2563EB)),
                                    ),
                                  ),
                                  onSubmitted: (_) => _sendMessage(),
                                ),
                              ),
                              const SizedBox(width: 12),
                              FilledButton(
                                onPressed: _sending ? null : _sendMessage,
                                style: FilledButton.styleFrom(
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                                ),
                                child: _sending
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : const Icon(Icons.send_rounded),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SellerConversationMessage {
  const _SellerConversationMessage({
    required this.messageId,
    required this.conversationId,
    required this.senderId,
    required this.messageText,
    required this.createdAt,
  });

  factory _SellerConversationMessage.fromMap(Map<String, dynamic> map) {
    return _SellerConversationMessage(
      messageId: _asInt(map['message_id']),
      conversationId: _asInt(map['conversation_id']),
      senderId: _asInt(map['sender_id']),
      messageText: (map['message_text'] ?? '').toString().trim(),
      createdAt: _asDateTime(map['created_at']),
    );
  }

  final int messageId;
  final int conversationId;
  final int senderId;
  final String messageText;
  final DateTime? createdAt;
}

class _SellerConversationBubble extends StatelessWidget {
  const _SellerConversationBubble({
    required this.message,
    required this.isCurrentUser,
    required this.counterpartLabel,
  });

  final _SellerConversationMessage message;
  final bool isCurrentUser;
  final String counterpartLabel;

  @override
  Widget build(BuildContext context) {
    final bubbleColor = isCurrentUser ? const Color(0xFF2563EB) : Colors.white;
    final textColor = isCurrentUser ? Colors.white : const Color(0xFF0F172A);
    final subtitleColor = isCurrentUser ? Colors.white.withValues(alpha: 0.82) : const Color(0xFF64748B);

    return Align(
      alignment: isCurrentUser ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: bubbleColor,
            borderRadius: BorderRadius.circular(18),
            border: isCurrentUser ? null : Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: const [BoxShadow(color: Color(0x120F172A), blurRadius: 12, offset: Offset(0, 6))],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isCurrentUser ? 'You' : counterpartLabel,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(color: subtitleColor, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(message.messageText, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: textColor, height: 1.45)),
              const SizedBox(height: 8),
              Text(_formatMessageTime(message.createdAt), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: subtitleColor)),
            ],
          ),
        ),
      ),
    );
  }
}

class _SellerNoticeCard extends StatelessWidget {
  const _SellerNoticeCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFDBEAFE)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFDBEAFE),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.info_outline_rounded, color: Color(0xFF2563EB), size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF334155), height: 1.45))),
        ],
      ),
    );
  }
}

class _SellerEmptyCard extends StatelessWidget {
  const _SellerEmptyCard({required this.icon, required this.title, required this.subtitle});

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(icon, color: const Color(0xFF2563EB), size: 28),
          ),
          const SizedBox(height: 14),
          Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
          ),
        ],
      ),
    );
  }
}

List<Map<String, dynamic>> _mapRows(dynamic rows) {
  return rows is List ? rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList() : const <Map<String, dynamic>>[];
}

int _asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

DateTime? _asDateTime(Object? value) {
  final raw = value?.toString();
  if (raw == null || raw.isEmpty) {
    return null;
  }
  return DateTime.tryParse(raw)?.toLocal();
}

String _formatMessageTime(DateTime? value) {
  if (value == null) {
    return 'Just now';
  }
  final local = value.toLocal();
  final hour = local.hour > 12 ? local.hour - 12 : (local.hour == 0 ? 12 : local.hour);
  final suffix = local.hour >= 12 ? 'PM' : 'AM';
  return '${_month(local.month)} ${local.day}, $hour:${local.minute.toString().padLeft(2, '0')} $suffix';
}

String _month(int month) {
  return const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][month - 1];
}

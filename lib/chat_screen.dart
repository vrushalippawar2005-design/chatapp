import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:animated_text_kit/animated_text_kit.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

class ChatScreen extends StatefulWidget {
  final String friendUid;
  final String friendNumber;

  const ChatScreen({
    super.key,
    required this.friendUid,
    required this.friendNumber,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  // ============================================================
  // SERVICES
  // ============================================================
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseStorage _storage = FirebaseStorage.instance;
  final ImagePicker _imagePicker = ImagePicker();
  final AudioRecorder _record = AudioRecorder();

  // ============================================================
  // CONTROLLERS
  // ============================================================
  final TextEditingController messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  // ============================================================
  // ENCRYPTION
  // ============================================================
  late final enc.Key key;
  late final enc.IV iv;
  late final enc.Encrypter encrypter;
  late String myUid;

  // ============================================================
  // CHAT STREAM
  // ============================================================
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _messagesStream;

  // ============================================================
  // CHAT STATE
  // ============================================================
  String? quotedMessageId;
  String? quotedMessageText;
  String? quotedMessageSender;
  String? chatBackgroundUrl;
  bool isRecording = false;
  String? recordingPath;

  Timer? _typingTimer;
  bool _isTypingStatusActive = false;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _chatSubscription;

  // ============================================================
  // SEEN MESSAGE CONTROL
  // ============================================================
  final Set<String> _pendingSeenMessageIds = {};

  // ============================================================
  // SCROLL CONTROL
  // ============================================================
  bool _initialScrollDone = false;
  bool _isNearBottom = true;
  int _previousMessageCount = 0;

  // ============================================================
  // LIFECYCLE
  // ============================================================
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    myUid = _auth.currentUser!.uid;

    // AES-256
    key = enc.Key.fromUtf8('12345678901234567890123456789012');
    iv = enc.IV.fromUtf8('1234567890123456');
    encrypter = enc.Encrypter(enc.AES(key));

    final chatId = getChatId();
    

    // FIXED: Reversed the query for Reverse ListView
    _messagesStream = _firestore
        .collection('chats')
        .doc(chatId)
        .collection('messages')
        .orderBy('timestamp', descending: true) 
        .limit(100)
        .snapshots();

    _scrollController.addListener(_handleScroll);
    _listenChatBackground();
    _setOnlineStatus(true);
    messageController.addListener(_handleTyping);
  }

  // ADDED: Handle background and foreground state for better performance and online status
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _setOnlineStatus(true);
    } else {
      _setOnlineStatus(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _setOnlineStatus(false);
    _setTypingStatus(false);
    _typingTimer?.cancel();
    messageController.removeListener(_handleTyping);
    messageController.dispose();
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    _chatSubscription?.cancel();
    _record.dispose();
    super.dispose();
  }

  // ============================================================
  // CHAT ID
  // ============================================================
  String getChatId() {
    final ids = [myUid, widget.friendUid];
    ids.sort();
    return ids.join('_');
  }

  // ============================================================
  // ENCRYPTION
  // ============================================================
  String encryptMsg(String text) {
    return encrypter.encrypt(text, iv: iv).base64;
  }

  String decryptMsg(String text) {
    try {
      return encrypter.decrypt64(text, iv: iv);
    } catch (_) {
      return text;
    }
  }

  // ============================================================
  // ONLINE STATUS
  // ============================================================
  Future<void> _setOnlineStatus(bool online) async {
    try {
      await _firestore.collection('profiles').doc(myUid).set(
        {
          'online': online,
          if (!online) 'lastSeen': FieldValue.serverTimestamp(),
          if (!online) 'typingTo': null,
        },
        SetOptions(merge: true),
      );
    } catch (e) {
      debugPrint('Online status error: $e');
    }
  }

  // ============================================================
  // TYPING
  // ============================================================
  void _handleTyping() {
    final hasText = messageController.text.trim().isNotEmpty;
    _setTypingStatus(hasText);
  }

  void _setTypingStatus(bool isTyping) {
    _typingTimer?.cancel();
    if (isTyping) {
      if (!_isTypingStatusActive) {
        _isTypingStatusActive = true;
        _firestore.collection('profiles').doc(myUid).set(
          {'typingTo': widget.friendUid},
          SetOptions(merge: true),
        );
      }
      _typingTimer = Timer(const Duration(milliseconds: 1800), () {
        _setTypingStatus(false);
      });
    } else {
      if (_isTypingStatusActive) {
        _isTypingStatusActive = false;
        _firestore.collection('profiles').doc(myUid).set(
          {'typingTo': null},
          SetOptions(merge: true),
        );
      }
    }
  }

  // ============================================================
  // CHAT BACKGROUND
  // ============================================================
  void _listenChatBackground() {
    final chatId = getChatId();
    _chatSubscription = _firestore
        .collection('chats')
        .doc(chatId)
        .snapshots()
        .listen((snapshot) {
      if (!mounted) return;
      final data = snapshot.data();
      final url = data?['backgroundImage'] as String?;
      if (url != chatBackgroundUrl) {
        setState(() {
          chatBackgroundUrl = url;
        });
      }
    });
  }

  Future<void> _setChatBackground(String imageUrl) async {
    try {
      final chatId = getChatId();
      await _firestore.collection('chats').doc(chatId).set(
        {'backgroundImage': imageUrl},
        SetOptions(merge: true),
      );
      if (!mounted) return;
      setState(() {
        chatBackgroundUrl = imageUrl;
      });
    } catch (e) {
      debugPrint('Background error: $e');
    }
  }

  // ============================================================
  // IMAGE UPLOAD
  // ============================================================
  Future<String> uploadImageUniversal(XFile picked) async {
    const cloudName = 'dvxnmsryu';
    const uploadPreset = 'flutter_upload';
    final uri = Uri.parse('https://api.cloudinary.com/v1_1/$cloudName/image/upload');
    final request = http.MultipartRequest('POST', uri);
    request.fields['upload_preset'] = uploadPreset;
    request.fields['folder'] = 'chat_images';

    if (kIsWeb) {
      final bytes = await picked.readAsBytes();
      request.files.add(http.MultipartFile.fromBytes('file', bytes, filename: 'chat_image.jpg'));
    } else {
      request.files.add(await http.MultipartFile.fromPath('file', picked.path));
    }

    final response = await request.send();
    final body = await response.stream.bytesToString();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Image upload failed: $body');
    }
    final data = jsonDecode(body) as Map<String, dynamic>;
    final url = data['secure_url'] as String?;
    if (url == null || url.isEmpty) {
      throw Exception('Cloudinary URL missing');
    }
    return url;
  }

  // ============================================================
  // PICK BACKGROUND
  // ============================================================
  Future<void> pickChatBackground() async {
    try {
      final picked = await _imagePicker.pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 75);
      if (picked == null) return;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Uploading background...')));
      final url = await uploadImageUniversal(picked);
      await _setChatBackground(url);
    } catch (e) {
      debugPrint('Background upload error: $e');
    }
  }

  // ============================================================
  // SEEN MESSAGES
  // ============================================================
  void _markMessagesAsSeen(List<QueryDocumentSnapshot<Map<String, dynamic>>> messages) {
    final unread = messages.where((doc) {
      final data = doc.data();
      return data['receiver'] == myUid && data['seen'] != true && !_pendingSeenMessageIds.contains(doc.id);
    }).toList();

    if (unread.isEmpty) return;
    final ids = unread.map((e) => e.id).toSet();
    _pendingSeenMessageIds.addAll(ids);
    final batch = _firestore.batch();
    for (final doc in unread) {
      batch.update(doc.reference, {'seen': true});
    }
    batch.commit().catchError((error) {
      _pendingSeenMessageIds.removeAll(ids);
      debugPrint('Seen update failed: $error');
    });
  }

  // ============================================================
  // SCROLL LISTENER (FIXED FOR REVERSE)
  // ============================================================
  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    // In a reversed list, pixels = 0 means bottom of the chat.
    _isNearBottom = _scrollController.position.pixels < 180;
  }

  // ============================================================
  // SCROLL TO BOTTOM (FIXED FOR REVERSE)
  // ============================================================
  void _scrollToBottom({bool animated = true}) {
    if (!_scrollController.hasClients) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      
      const target = 0.0; // The bottom is at 0.0 in reverse mode

      if (animated) {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      } else {
        _scrollController.jumpTo(target);
      }
    });
  }

  // ============================================================
  // MESSAGE STREAM CHANGE
  // ============================================================
  void _handleMessagesChanged(List<QueryDocumentSnapshot<Map<String, dynamic>>> messages) {
    final currentCount = messages.length;
    if (!_initialScrollDone) {
      _previousMessageCount = currentCount;
      _initialScrollDone = true;
      _scrollToBottom(animated: false);
      return;
    }
    final newMessages = currentCount > _previousMessageCount;
    if (newMessages) {
      if (_isNearBottom) {
        _scrollToBottom();
      }
    }
    _previousMessageCount = currentCount;
  }

  // ============================================================
  // QUOTE
  // ============================================================
  void _setQuote(Map<String, dynamic> data, String messageId) {
    final encrypted = data['message'];
    String text = '';
    if (encrypted is String && encrypted.isNotEmpty) {
      text = decryptMsg(encrypted);
    } else if (data['text'] is String) {
      text = data['text'];
    }
    setState(() {
      quotedMessageId = messageId;
      quotedMessageText = text;
      quotedMessageSender = data['sender'] == myUid ? 'You' : 'Friend';
    });
  }

  void _clearQuote() {
    setState(() {
      quotedMessageId = null;
      quotedMessageText = null;
      quotedMessageSender = null;
    });
  }

  // ============================================================
  // SEND MESSAGE
  // ============================================================
  Future<bool> sendMessage(String text, {String? imageUrl, String? audioUrl}) async {
    final cleanText = text.trim();
    if (cleanText.isEmpty && imageUrl == null && audioUrl == null) {
      return false;
    }
    try {
      final chatId = getChatId();
      final encryptedText = cleanText.isNotEmpty ? encryptMsg(cleanText) : null;
      final data = <String, dynamic>{
        'sender': myUid,
        'receiver': widget.friendUid,
        'seen': false,
        'timestamp': FieldValue.serverTimestamp(),
      };
      if (encryptedText != null) data['message'] = encryptedText;
      if (imageUrl != null) data['image'] = imageUrl;
      if (audioUrl != null) data['audio'] = audioUrl;
      if (quotedMessageId != null) {
        data['quote'] = {'id': quotedMessageId, 'sender': quotedMessageSender, 'text': quotedMessageText};
      }
      
      _setTypingStatus(false);
      messageController.clear();
      _clearQuote();
      
      // Since it's a reversed list, we smoothly animate to top (offset 0.0) right away
      _scrollToBottom();

      await _firestore.collection('chats').doc(chatId).collection('messages').add(data);
      await _firestore.collection('chats').doc(chatId).set(
        {
          'participants': [myUid, widget.friendUid],
          'lastMessage': cleanText.isNotEmpty ? cleanText : imageUrl != null ? '📷 Image' : '🎵 Audio',
          'lastTimestamp': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      return true;
    } catch (e, stack) {
      debugPrint('sendMessage error: $e\n$stack');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Message failed to send.')));
      }
      return false;
    }
  }

  // ============================================================
  // PICK IMAGE
  // ============================================================
  Future<void> pickImage(ImageSource source) async {
    try {
      final picked = await _imagePicker.pickImage(source: source, maxWidth: 1280, imageQuality: 78);
      if (picked == null) return;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Uploading image...')));
      final url = await uploadImageUniversal(picked);
      await sendMessage('', imageUrl: url);
    } catch (e) {
      debugPrint('pickImage error: $e');
    }
  }

  // ============================================================
  // RECORDING
  // ============================================================
  Future<void> startRecording() async {
    try {
      final allowed = await _record.hasPermission();
      if (!allowed) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Microphone permission required.')));
        return;
      }
      final tempDir = await getTemporaryDirectory();
      final fileName = '${DateTime.now().millisecondsSinceEpoch}.m4a';
      recordingPath = '${tempDir.path}/$fileName';
      if (!await Directory(tempDir.path).exists()) {
        await Directory(tempDir.path).create(recursive: true);
      }
      setState(() => isRecording = true);
      await _record.start(const RecordConfig(), path: recordingPath!);
    } catch (e) {
      debugPrint('startRecording error: $e');
      if (mounted) setState(() => isRecording = false);
    }
  }

  Future<void> stopRecording() async {
    try {
      final path = recordingPath;
      if (path == null) return;
      await _record.stop();
      if (mounted) setState(() => isRecording = false);
      final file = File(path);
      if (!await file.exists()) return;
      final fileName = DateTime.now().millisecondsSinceEpoch.toString();
      final snapshot = await _storage.ref('chat_audio/$fileName').putFile(file);
      final url = await snapshot.ref.getDownloadURL();
      await sendMessage('', audioUrl: url);
      try {
        await file.delete();
      } catch (_) {}
      recordingPath = null;
    } catch (e) {
      debugPrint('stopRecording error: $e');
      if (mounted) setState(() => isRecording = false);
    }
  }

  // ============================================================
  // DELETE MESSAGE
  // ============================================================
  Future<void> deleteMessage(String messageId) async {
    try {
      await _firestore.collection('chats').doc(getChatId()).collection('messages').doc(messageId).delete();
    } catch (e) {
      debugPrint('Delete message error: $e');
    }
  }

  // ============================================================
  // DELETE CHAT
  // ============================================================
  Future<void> deleteEntireChat() async {
    try {
      final chatRef = _firestore.collection('chats').doc(getChatId());
      final messages = await chatRef.collection('messages').get();
      const batchSize = 450;
      for (int i = 0; i < messages.docs.length; i += batchSize) {
        final batch = _firestore.batch();
        final end = (i + batchSize).clamp(0, messages.docs.length);
        for (int j = i; j < end; j++) {
          batch.delete(messages.docs[j].reference);
        }
        await batch.commit();
      }
      await chatRef.delete();
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      debugPrint('Delete chat error: $e');
    }
  }

  // ============================================================
  // MESSAGE OPTIONS
  // ============================================================
  void _showMessageOptions(String messageId, bool isMyMessage, Map<String, dynamic> data) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF14263A),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.reply, color: Colors.tealAccent),
                title: const Text('Reply', style: TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(ctx);
                  _setQuote(data, messageId);
                },
              ),
              if (isMyMessage)
                ListTile(
                  leading: const Icon(Icons.delete, color: Colors.redAccent),
                  title: const Text('Delete Message', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(ctx);
                    deleteMessage(messageId);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.close, color: Colors.white70),
                title: const Text('Cancel', style: TextStyle(color: Colors.white)),
                onTap: () => Navigator.pop(ctx),
              ),
            ],
          ),
        );
      },
    );
  }

  // ============================================================
  // DELETE CHAT CONFIRMATION
  // ============================================================
  void _showDeleteChatConfirmation() {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF14263A),
          title: const Text('Delete Chat', style: TextStyle(color: Colors.white)),
          content: const Text('Are you sure you want to delete this entire chat?', style: TextStyle(color: Colors.white70)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                deleteEntireChat();
              },
              child: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
            ),
          ],
        );
      },
    );
  }

  // ============================================================
  // EMOJI
  // ============================================================
  void _openEmojiPicker() {
    const emojis = [
      '😀', '😃', '😄', '😁', '😆', '😅', '😂', '🤣', '🥰', '😍', '😘', '😊', '😉', '😌', '🙂', '🙃',
      '🤗', '🤭', '🤫', '🤔', '😎', '🥳', '😇', '😋', '😜', '🤪', '😝', '🫠', '😏', '😒', '🙄', '😬',
      '❤️', '🩷', '🧡', '💛', '💚', '💙', '💜', '🖤', '🤍', '💕', '💞', '💓', '💗', '💖', '💘', '💝',
      '🔥', '✨', '💯', '👍', '👎', '👏', '🙌', '🙏', '🤝', '🎉',
    ];
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF14263A),
      builder: (ctx) {
        return SafeArea(
          child: GridView.builder(
            padding: const EdgeInsets.all(12),
            shrinkWrap: true,
            itemCount: emojis.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 8),
            itemBuilder: (_, index) {
              final emoji = emojis[index];
              return IconButton(
                onPressed: () {
                  final text = messageController.text;
                  final selection = messageController.selection;
                  final start = selection.start >= 0 ? selection.start : text.length;
                  final end = selection.end >= 0 ? selection.end : text.length;
                  final newText = text.replaceRange(start, end, emoji);
                  messageController.text = newText;
                  messageController.selection = TextSelection.collapsed(offset: newText.length);
                  Navigator.pop(ctx);
                },
                icon: Text(emoji, style: const TextStyle(fontSize: 25)),
              );
            },
          ),
        );
      },
    );
  }

  // ============================================================
  // ATTACHMENT SHEET
  // ============================================================
  void _openAttachmentSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF14263A),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo, color: Colors.tealAccent),
                title: const Text('Gallery', style: TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(ctx);
                  pickImage(ImageSource.gallery);
                },
              ),
              ListTile(
                leading: const Icon(Icons.camera_alt, color: Colors.tealAccent),
                title: const Text('Camera', style: TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(ctx);
                  pickImage(ImageSource.camera);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  // ============================================================
  // FULL SCREEN IMAGE
  // ============================================================
  void _openFullScreenImage(String imageUrl) {
    showDialog(
      context: context,
      barrierColor: Colors.black,
      builder: (ctx) {
        return GestureDetector(
          onTap: () => Navigator.pop(ctx),
          child: Center(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 4,
              child: Image.network(imageUrl, fit: BoxFit.contain),
            ),
          ),
        );
      },
    );
  }

  // ============================================================
  // APP BAR
  // ============================================================
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF081827),
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0D1F36),
        elevation: 0,
        titleSpacing: 0,
        title: ChatProfileHeader(
          friendUid: widget.friendUid,
          friendNumber: widget.friendNumber,
          myUid: myUid,
          firestore: _firestore,
        ),
        actions: [
          const Icon(Icons.videocam_outlined),
          const SizedBox(width: 14),
          const Icon(Icons.call_outlined),
          const SizedBox(width: 10),
          PopupMenuButton<String>(
            color: const Color(0xFF14263A),
            onSelected: (value) {
              if (value == 'delete_chat') _showDeleteChatConfirmation();
              if (value == 'change_bg') pickChatBackground();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'change_bg',
                child: Text('Change Background', style: TextStyle(color: Colors.white)),
              ),
              const PopupMenuItem(
                value: 'delete_chat',
                child: Text('Delete Chat', style: TextStyle(color: Colors.redAccent)),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Container(
              decoration: chatBackgroundUrl != null
                  ? BoxDecoration(
                      image: DecorationImage(image: NetworkImage(chatBackgroundUrl!), fit: BoxFit.cover),
                    )
                  : const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xFF0D1F36), Color(0xFF012032), Color(0xFF081E37)],
                      ),
                    ),
              child: MessagesList(
                stream: _messagesStream,
                controller: _scrollController,
                myUid: myUid,
                decryptMsg: decryptMsg,
                onReply: _setQuote,
                onLongPress: _showMessageOptions,
                onSeen: _markMessagesAsSeen,
                onStreamChanged: _handleMessagesChanged,
                onOpenImage: _openFullScreenImage,
              ),
            ),
          ),
          ChatInput(
            controller: messageController,
            isRecording: isRecording,
            quotedText: quotedMessageText,
            quotedSender: quotedMessageSender,
            onEmoji: _openEmojiPicker,
            onAttachment: _openAttachmentSheet,
            onSend: () async {
              final text = messageController.text;
              await sendMessage(text);
            },
            onStartRecording: startRecording,
            onStopRecording: stopRecording,
            onClearQuote: _clearQuote,
          ),
        ],
      ),
    );
  }
}

// =================================================================
// PROFILE HEADER
// =================================================================
class ChatProfileHeader extends StatelessWidget {
  final String friendUid;
  final String friendNumber;
  final String myUid;
  final FirebaseFirestore firestore;

  const ChatProfileHeader({
    super.key,
    required this.friendUid,
    required this.friendNumber,
    required this.myUid,
    required this.firestore,
  });

  String formatLastSeen(Timestamp? timestamp) {
    if (timestamp == null) return '';
    final date = timestamp.toDate();
    final diff = DateTime.now().difference(date);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays == 1) return 'yesterday';
    return '${diff.inDays}d ago';
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: firestore.collection('profiles').doc(friendUid).snapshots(),
      builder: (context, snapshot) {
        final data = snapshot.data?.data() ?? {};
        final name = (data['name'] as String?) ?? friendNumber;
        final image = (data['profileImage'] as String?) ?? '';
        final online = data['online'] == true;
        final typingTo = data['typingTo'] as String?;
        final typing = typingTo == myUid;
        final lastSeen = data['lastSeen'] as Timestamp?;

        return Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundImage: image.isNotEmpty ? NetworkImage(image) : null,
              child: image.isEmpty ? const Icon(Icons.person, color: Colors.white) : null,
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 1),
                if (typing)
                  AnimatedTextKit(
                    animatedTexts: [
                      TyperAnimatedText(
                        'typing...',
                        textStyle: const TextStyle(color: Colors.lightGreenAccent, fontSize: 11),
                        speed: const Duration(milliseconds: 120),
                      ),
                    ],
                    repeatForever: true,
                    pause: Duration.zero,
                  )
                else
                  Text(
                    online
                        ? 'online'
                        : lastSeen != null
                            ? 'last seen ${formatLastSeen(lastSeen)}'
                            : 'offline',
                    style: const TextStyle(color: Colors.white60, fontSize: 11),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

// =================================================================
// MESSAGES LIST (FIXED: reverse: true)
// =================================================================
class MessagesList extends StatelessWidget {
  final Stream<QuerySnapshot<Map<String, dynamic>>> stream;
  final ScrollController controller;
  final String myUid;
  final String Function(String) decryptMsg;
  final Function(Map<String, dynamic>, String) onReply;
  final Function(String, bool, Map<String, dynamic>) onLongPress;
  final Function(List<QueryDocumentSnapshot<Map<String, dynamic>>>) onSeen;
  final Function(List<QueryDocumentSnapshot<Map<String, dynamic>>>) onStreamChanged;
  final Function(String) onOpenImage;

  const MessagesList({
    super.key,
    required this.stream,
    required this.controller,
    required this.myUid,
    required this.decryptMsg,
    required this.onReply,
    required this.onLongPress,
    required this.onSeen,
    required this.onStreamChanged,
    required this.onOpenImage,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final messages = snapshot.data?.docs ?? [];

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            onSeen(messages);
            onStreamChanged(messages);
          }
        });

        if (messages.isEmpty) {
          return const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.favorite, size: 42, color: Colors.white24),
                SizedBox(height: 10),
                Text('Start your conversation ❤️', style: TextStyle(color: Colors.white54, fontSize: 14)),
              ],
            ),
          );
        }

        return ListView.builder(
          reverse: true, // FIXED: This prevents keyboard from hiding last messages
          controller: controller,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 14),
          itemCount: messages.length,
          itemBuilder: (context, index) {
            final doc = messages[index];
            final data = doc.data();
            final isMe = data['sender'] == myUid;

            return RepaintBoundary(
              key: ValueKey(doc.id),
              child: ChatMessageBubble(
                messageId: doc.id,
                data: data,
                isMe: isMe,
                decryptMsg: decryptMsg,
                onReply: () => onReply(data, doc.id),
                onLongPress: () => onLongPress(doc.id, isMe, data),
                onOpenImage: onOpenImage,
              ),
            );
          },
        );
      },
    );
  }
}

// =================================================================
// MESSAGE BUBBLE
// =================================================================
class ChatMessageBubble extends StatelessWidget {
  final String messageId;
  final Map<String, dynamic> data;
  final bool isMe;
  final String Function(String) decryptMsg;
  final VoidCallback onReply;
  final VoidCallback onLongPress;
  final Function(String) onOpenImage;

  const ChatMessageBubble({
    super.key,
    required this.messageId,
    required this.data,
    required this.isMe,
    required this.decryptMsg,
    required this.onReply,
    required this.onLongPress,
    required this.onOpenImage,
  });

  String formatTimestamp(dynamic value) {
    if (value is! Timestamp) return '';
    final dt = value.toDate();
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final encrypted = data['message'];
    final text = encrypted is String && encrypted.isNotEmpty ? decryptMsg(encrypted) : '';
    final imageUrl = data['image'] as String? ?? '';
    final audioUrl = data['audio'] as String? ?? '';
    final quote = data['quote'] as Map<String, dynamic>?;
    final seen = data['seen'] == true;

    return SwipeToReply(
      isMe: isMe,
      onReply: onReply,
      child: Align(
        alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
        child: GestureDetector(
          onLongPress: onLongPress,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 5),
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 7),
            constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
            decoration: BoxDecoration(
              color: isMe ? const Color(0xFF00787C) : const Color(0xFF1B2C3F),
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(17),
                topRight: const Radius.circular(17),
                bottomLeft: Radius.circular(isMe ? 17 : 3),
                bottomRight: Radius.circular(isMe ? 3 : 17),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (quote != null)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(9),
                      border: const Border(left: BorderSide(color: Colors.tealAccent, width: 3)),
                    ),
                    child: Text(
                      '${quote['sender'] ?? 'Quoted'}\n${quote['text'] ?? ''}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                if (text.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.28)),
                  ),
                if (imageUrl.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: GestureDetector(
                      onTap: () => onOpenImage(imageUrl),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.network(
                          imageUrl,
                          width: 210,
                          height: 185,
                          fit: BoxFit.cover,
                          cacheWidth: 420,
                          cacheHeight: 370,
                          filterQuality: FilterQuality.low,
                          errorBuilder: (_, __, ___) {
                            return Container(
                              width: 210,
                              height: 185,
                              alignment: Alignment.center,
                              color: Colors.black26,
                              child: const Icon(Icons.broken_image, color: Colors.white54),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                if (audioUrl.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: AudioMessage(url: audioUrl),
                  ),
                const SizedBox(height: 3),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      formatTimestamp(data['timestamp']),
                      style: const TextStyle(fontSize: 9, color: Colors.white54),
                    ),
                    if (isMe) ...[
                      const SizedBox(width: 3),
                      Icon(seen ? Icons.done_all : Icons.done, size: 14, color: seen ? Colors.lightBlueAccent : Colors.white54),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// =================================================================
// AUDIO MESSAGE
// =================================================================
class AudioMessage extends StatefulWidget {
  final String url;
  const AudioMessage({super.key, required this.url});

  @override
  State<AudioMessage> createState() => _AudioMessageState();
}

class _AudioMessageState extends State<AudioMessage> {
  late final AudioPlayer _player;
  bool _playing = false;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _player = AudioPlayer();
    _player.playerStateStream.listen((state) {
      if (!mounted) return;
      final playing = state.playing;
      if (state.processingState == ProcessingState.completed) {
        _player.seek(Duration.zero);
        _player.pause();
      }
      if (_playing != playing) {
        setState(() => _playing = playing);
      }
    });
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    try {
      if (_playing) {
        await _player.pause();
        return;
      }
      setState(() => _loading = true);
      await _player.setUrl(widget.url);
      await _player.play();
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      debugPrint('Audio error: $e');
      if (mounted) setState(() { _loading = false; _playing = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _toggle,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.12),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_loading)
              const SizedBox(
                width: 30,
                height: 30,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.tealAccent),
              )
            else
              Icon(_playing ? Icons.pause_circle : Icons.play_circle, size: 31, color: Colors.tealAccent),
            const SizedBox(width: 7),
            const Text('Voice Message', style: TextStyle(color: Colors.white, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

// =================================================================
// SWIPE TO REPLY
// =================================================================
class SwipeToReply extends StatefulWidget {
  final Widget child;
  final bool isMe;
  final VoidCallback onReply;

  const SwipeToReply({super.key, required this.child, required this.isMe, required this.onReply});

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Animation<double>? _animation;
  double _offset = 0;
  bool _triggered = false;
  static const double threshold = 58;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
    _controller.addListener(() {
      final value = _animation?.value;
      if (value == null) return;
      if (mounted) setState(() => _offset = value);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _reset() {
    _animation = Tween<double>(begin: _offset, end: 0).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutBack));
    _controller.forward(from: 0);
    _triggered = false;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onHorizontalDragStart: (_) => _controller.stop(),
      onHorizontalDragUpdate: (details) {
        final delta = widget.isMe ? details.delta.dx : -details.delta.dx;
        setState(() {
          _offset = (_offset + delta).clamp(0.0, 92.0);
          _triggered = _offset >= threshold;
        });
      },
      onHorizontalDragEnd: (_) {
        if (_triggered) widget.onReply();
        _reset();
      },
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          if (_offset > 5)
            Positioned(
              left: widget.isMe ? null : 12,
              right: widget.isMe ? 12 : null,
              child: Opacity(
                opacity: (_offset / threshold).clamp(0.0, 1.0),
                child: Icon(
                  Icons.reply,
                  size: _triggered ? 27 : 22,
                  color: _triggered ? Colors.tealAccent : Colors.white54,
                ),
              ),
            ),
          Transform.translate(offset: Offset(widget.isMe ? _offset : -_offset, 0), child: widget.child),
        ],
      ),
    );
  }
}

// =================================================================
// CHAT INPUT
// =================================================================
class ChatInput extends StatefulWidget {
  final TextEditingController controller;
  final bool isRecording;
  final String? quotedText;
  final String? quotedSender;
  final VoidCallback onEmoji;
  final VoidCallback onAttachment;
  final Future<void> Function() onSend;
  final Future<void> Function() onStartRecording;
  final Future<void> Function() onStopRecording;
  final VoidCallback onClearQuote;

  const ChatInput({
    super.key,
    required this.controller,
    required this.isRecording,
    required this.quotedText,
    required this.quotedSender,
    required this.onEmoji,
    required this.onAttachment,
    required this.onSend,
    required this.onStartRecording,
    required this.onStopRecording,
    required this.onClearQuote,
  });

  @override
  State<ChatInput> createState() => _ChatInputState();
}

class _ChatInputState extends State<ChatInput> {
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTextChanged);
    _hasText = widget.controller.text.trim().isNotEmpty;
  }

  @override
  void didUpdateWidget(covariant ChatInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
    }
  }

  void _onTextChanged() {
    final value = widget.controller.text.trim().isNotEmpty;
    if (value != _hasText && mounted) setState(() => _hasText = value);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 5, 8, 7),
        decoration: const BoxDecoration(color: Color(0xFF0D1F36)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.quotedText != null)
              Container(
                margin: const EdgeInsets.only(left: 4, right: 4, bottom: 5),
                padding: const EdgeInsets.fromLTRB(10, 7, 5, 7),
                decoration: BoxDecoration(
                  color: const Color(0xFF1B2C3F),
                  borderRadius: BorderRadius.circular(12),
                  border: const Border(left: BorderSide(color: Colors.tealAccent, width: 3)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Replying to ${widget.quotedSender ?? 'Friend'}',
                            style: const TextStyle(color: Colors.tealAccent, fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.quotedText!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white70, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.onClearQuote,
                      icon: const Icon(Icons.close, size: 19, color: Colors.white60),
                    ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 46, maxHeight: 125),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1B2C3F),
                      borderRadius: BorderRadius.circular(25),
                      border: Border.all(color: Colors.white10),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        IconButton(
                          splashRadius: 22,
                          onPressed: widget.onEmoji,
                          icon: const Icon(Icons.emoji_emotions_outlined, color: Colors.white70, size: 24),
                        ),
                        Expanded(
                          child: TextField(
                            controller: widget.controller,
                            keyboardType: TextInputType.multiline,
                            textInputAction: TextInputAction.newline,
                            minLines: 1,
                            maxLines: 4,
                            style: const TextStyle(color: Colors.white, fontSize: 15),
                            cursorColor: Colors.tealAccent,
                            decoration: const InputDecoration(
                              hintText: 'Message',
                              hintStyle: TextStyle(color: Colors.white38, fontSize: 15),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: EdgeInsets.only(top: 12, bottom: 12),
                            ),
                          ),
                        ),
                        IconButton(
                          splashRadius: 22,
                          onPressed: widget.onAttachment,
                          icon: const Icon(Icons.attach_file, color: Colors.white70, size: 23),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                GestureDetector(
                  onTap: widget.isRecording ? null : _hasText ? () async { await widget.onSend(); } : null,
                  onLongPress: !_hasText ? widget.onStartRecording : null,
                  onLongPressUp: !_hasText ? widget.onStopRecording : null,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 47,
                    height: 47,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: widget.isRecording ? Colors.redAccent : const Color(0xFF00787C),
                    ),
                    child: Icon(
                      widget.isRecording ? Icons.mic : _hasText ? Icons.send : Icons.mic_none,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
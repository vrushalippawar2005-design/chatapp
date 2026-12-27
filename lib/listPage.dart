import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'chat_screen.dart';
import 'landingPage.dart';

class FriendsListPage extends StatefulWidget {
  const FriendsListPage({super.key});

  @override
  State<FriendsListPage> createState() => _FriendsListPageState();
}

class _FriendsListPageState extends State<FriendsListPage> {
  final TextEditingController searchController = TextEditingController();
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  bool obscureNumber = true;
  String actualFriendNumber = "";

  // profile
  void showMyProfileDialog() async {
    final uid = _auth.currentUser!.uid;

    final profileDoc = await _firestore.collection('profiles').doc(uid).get();

    final userDoc = await _firestore.collection('users').doc(uid).get();

    final profileData = profileDoc.data() ?? {};
    final userData = userDoc.data() ?? {};

    final String name = profileData['name'] ?? 'Unknown';
    final String number = userData['number'] ?? '';
    final String? imageUrl = profileData['profileImage'];

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) {
        bool dialogObscureNumber = true;

        return StatefulBuilder(
          builder: (context, setDialogState) {
            return Dialog(
              backgroundColor: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.all(25),
                decoration: BoxDecoration(
                  color: const Color(0xFF162A31),
                  borderRadius: BorderRadius.circular(25),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Profile Photo
                    CircleAvatar(
                      radius: 55,
                      backgroundImage: imageUrl != null && imageUrl.isNotEmpty
                          ? NetworkImage(imageUrl)
                          : null,
                      child: imageUrl == null || imageUrl.isEmpty
                          ? const Icon(
                              Icons.person,
                              size: 55,
                              color: Colors.white70,
                            )
                          : null,
                    ),

                    const SizedBox(height: 20),

                    // Name
                    Text(
                      name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    const SizedBox(height: 10),

                    // Number Hide / Show
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          dialogObscureNumber ? "••••••••••" : number,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 16,
                          ),
                        ),

                        IconButton(
                          icon: Icon(
                            dialogObscureNumber
                                ? Icons.visibility_off
                                : Icons.visibility,
                            color: Colors.white70,
                          ),
                          onPressed: () {
                            setDialogState(() {
                              dialogObscureNumber = !dialogObscureNumber;
                            });
                          },
                        ),
                      ],
                    ),

                    const SizedBox(height: 20),

                    // Close
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.tealAccent,
                          foregroundColor: Colors.black,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () {
                          Navigator.pop(context);
                        },
                        child: const Text("Close"),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ✅ DELETE FUNCTION
  void deleteFriend(String friendUid) async {
    final myUid = _auth.currentUser!.uid;

    await _firestore
        .collection('friends')
        .doc(myUid)
        .collection('list')
        .doc(friendUid)
        .delete();

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text("Friend Deleted ❌")));
  }

  // ✅ DELETE DIALOG
  void showDeleteDialog(String friendUid, String name) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: Colors.black,
          title: const Text(
            "Delete Friend",
            style: TextStyle(color: Colors.white),
          ),
          content: Text(
            "Remove $name from your friends?",
            style: const TextStyle(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel"),
            ),
            TextButton(
              onPressed: () {
                deleteFriend(friendUid);
                Navigator.pop(context);
              },
              child: const Text("Delete", style: TextStyle(color: Colors.red)),
            ),
          ],
        );
      },
    );
  }

  Stream<List<Map<String, dynamic>>> getRegisteredUsers() {
    final myUid = _auth.currentUser!.uid;
    return _firestore
        .collection('friends')
        .doc(myUid)
        .collection('list')
        .snapshots()
        .map(
          (snapshot) => snapshot.docs.map((doc) {
            var data = doc.data();
            return {
              ...data,
              'online': data['online'] ?? false,
              'lastSeen': data['lastSeen'] ?? null,
            };
          }).toList(),
        );
  }

  void showAddFriendDialog() {
    TextEditingController numberController = TextEditingController();

    showDialog(
      context: context,
      builder: (dialogContext) {
        bool dialogObscureNumber = true;

        return StatefulBuilder(
          builder: (context, setDialogState) {
            return Dialog(
              backgroundColor: Colors.transparent,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(25),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 25, sigmaY: 25),
                  child: Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.white.withOpacity(0.12),
                          Colors.white.withOpacity(0.05),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(25),
                      border: Border.all(color: Colors.white.withOpacity(0.2)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.person_add,
                          color: Colors.tealAccent,
                          size: 35,
                        ),

                        const SizedBox(height: 10),

                        const Text(
                          "Add Friend",
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),

                        const SizedBox(height: 18),

                        // FRIEND NUMBER FIELD
                        Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            TextField(
                              controller: numberController,

                              keyboardType: TextInputType.phone,

                              enableSuggestions: false,
                              autocorrect: false,

                              // IMPORTANT:
                              // obscureText वापरायचा नाही
                              obscureText: false,

                              onChanged: (value) {
                                setDialogState(() {});
                              },

                              // Actual number hidden when eye OFF
                              style: TextStyle(
                                color: dialogObscureNumber
                                    ? Colors.transparent
                                    : Colors.white,
                                fontSize: 16,
                              ),

                              cursorColor: dialogObscureNumber
                                  ? Colors.transparent
                                  : Colors.white,

                              decoration: InputDecoration(
                                hintText: "Enter Friend Number",
                                hintStyle: const TextStyle(
                                  color: Colors.white70,
                                ),

                                filled: true,
                                fillColor: Colors.white.withOpacity(0.05),

                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(15),
                                  borderSide: BorderSide.none,
                                ),

                                suffixIcon: IconButton(
                                  icon: Icon(
                                    dialogObscureNumber
                                        ? Icons.visibility_off
                                        : Icons.visibility,
                                    color: Colors.white70,
                                  ),

                                  onPressed: () {
                                    setDialogState(() {
                                      dialogObscureNumber =
                                          !dialogObscureNumber;
                                    });
                                  },
                                ),
                              ),
                            ),

                            // BULLETS
                            if (dialogObscureNumber &&
                                numberController.text.isNotEmpty)
                              Positioned(
                                left: 16,
                                right: 60,
                                top: 0,
                                bottom: 0,
                                child: IgnorePointer(
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      '•' * numberController.text.length,
                                      maxLines: 1,
                                      overflow: TextOverflow.clip,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 18,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),

                        const SizedBox(height: 20),

                        Row(
                          children: [
                            // CANCEL
                            Expanded(
                              child: TextButton(
                                onPressed: () {
                                  Navigator.pop(dialogContext);
                                },
                                child: const Text(
                                  "Cancel",
                                  style: TextStyle(color: Colors.white70),
                                ),
                              ),
                            ),

                            // ADD
                            Expanded(
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.tealAccent,
                                  foregroundColor: Colors.black,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),

                                onPressed: () async {
                                  // ACTUAL NUMBER
                                  String number = numberController.text.trim();

                                  if (number.isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text("Enter Friend Number"),
                                      ),
                                    );
                                    return;
                                  }

                                  var userQuery = await _firestore
                                      .collection('users')
                                      .where('number', isEqualTo: number)
                                      .get();

                                  if (userQuery.docs.isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text("User Not Found ❌"),
                                      ),
                                    );
                                    return;
                                  }

                                  var userDoc = userQuery.docs.first;

                                  final friendUid = userDoc.id;
                                  final myUid = _auth.currentUser!.uid;

                                  if (friendUid == myUid) return;

                                  var profileDoc = await _firestore
                                      .collection('profiles')
                                      .doc(friendUid)
                                      .get();

                                  String name =
                                      profileDoc.data()?['name'] ?? 'Unknown';

                                  String? imageUrl = profileDoc
                                      .data()?['profileImage'];

                                  bool online =
                                      profileDoc.data()?['online'] ?? false;

                                  var lastSeen = profileDoc.data()?['lastSeen'];

                                  String userUidLink =
                                      profileDoc.data()?['uid-u'] ?? friendUid;

                                  var numberDoc = await _firestore
                                      .collection('users')
                                      .doc(userUidLink)
                                      .get();

                                  String friendNumber =
                                      numberDoc.data()?['number'] ?? '';

                                  await _firestore
                                      .collection('friends')
                                      .doc(myUid)
                                      .collection('list')
                                      .doc(friendUid)
                                      .set({
                                        'uid': friendUid,
                                        'name': name,
                                        'number': friendNumber,
                                        'profileImage': imageUrl,
                                        'online': online,
                                        'lastSeen': lastSeen,
                                      });

                                  Navigator.pop(dialogContext);
                                },

                                child: const Text("Add"),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  String formatLastSeen(Timestamp? ts) {
    if (ts == null) return "";
    DateTime dt = ts.toDate();
    return "${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}";
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      backgroundColor: Colors.black,

      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.transparent,
        title: const Text(
          "ChatApp",
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: Colors.white,
            fontSize: 28,
            letterSpacing: 1.5,
          ),
        ),
        centerTitle: false,

        actions: [
          IconButton(
            icon: const Icon(Icons.person, color: Colors.white, size: 28),
            onPressed: () {
              showMyProfileDialog();
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF0F2027), Color(0xFF203A43), Color(0xFF2C5364)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),

        child: Column(
          children: [
            const SizedBox(height: 120),

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 15),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(30),
                ),
                child: TextField(
                  controller: searchController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    icon: Icon(Icons.search, color: Colors.white70),
                    hintText: "Search chats",
                    hintStyle: TextStyle(color: Colors.white54),
                    border: InputBorder.none,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ),

            const SizedBox(height: 10),

            Expanded(
              child: StreamBuilder<List<Map<String, dynamic>>>(
                stream: getRegisteredUsers(),
                builder: (context, snapshot) {
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  var users = snapshot.data!;

                  return ListView.builder(
                    padding: const EdgeInsets.only(bottom: 80),
                    itemCount: users.length,
                    itemBuilder: (context, index) {
                      final user = users[index];

                      return Container(
                        margin: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          gradient: LinearGradient(
                            colors: [
                              Colors.white.withOpacity(0.08),
                              Colors.white.withOpacity(0.02),
                            ],
                          ),
                        ),
                        child: ListTile(
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ChatScreen(
                                  friendUid: user['uid'],
                                  friendNumber: user['number'],
                                ),
                              ),
                            );
                          },

                          // ✅ LONG PRESS DELETE
                          onLongPress: () {
                            showDeleteDialog(user['uid'], user['name']);
                          },

                          leading: Stack(
                            children: [
                              CircleAvatar(
                                radius: 26,
                                backgroundImage: user['profileImage'] != null
                                    ? NetworkImage(user['profileImage'])
                                    : null,
                                child: user['profileImage'] == null
                                    ? Text(user['name'][0].toUpperCase())
                                    : null,
                              ),
                              if (user['online'])
                                Positioned(
                                  bottom: 2,
                                  right: 2,
                                  child: Container(
                                    width: 10,
                                    height: 10,
                                    decoration: const BoxDecoration(
                                      color: Colors.greenAccent,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          title: Text(
                            user['name'],
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),

      floatingActionButton: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          FloatingActionButton(
            backgroundColor: Colors.tealAccent,
            onPressed: showAddFriendDialog,
            child: const Icon(Icons.person_add, color: Colors.black),
          ),
          const SizedBox(height: 12),
          FloatingActionButton(
            backgroundColor: Colors.redAccent,
            onPressed: () async {
              await _auth.signOut();
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(builder: (_) => const SplashPage()),
              );
            },
            child: const Icon(Icons.logout),
          ),
        ],
      ),
    );
  }
}

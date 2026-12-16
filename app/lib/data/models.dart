import 'dart:typed_data';

import 'package:hanashi_protocol/hanashi_protocol.dart';

/// Public profile of a user, as shown in lists and message headers.
class UserProfile {
  const UserProfile({required this.id, required this.displayName, this.avatar, this.card = ProfileCard.empty});

  /// `name@host`.
  final String id;
  final String displayName;

  /// Their profile picture (an encrypted blob), once they told us.
  final MediaRef? avatar;

  /// What else they tell about themself (status message, birthday), once
  /// this device has fetched it.
  final ProfileCard card;
}

class Conversation {
  const Conversation({required this.id, required this.members, required this.isDirect, this.title});

  final String id;

  /// Member user IDs, including the current user.
  final List<String> members;

  /// The chat of two contacts, rather than a group (which can have two people).
  final bool isDirect;

  /// A group's title, once its state reached this device; direct chats are
  /// titled after the other member.
  final String? title;

  bool get isGroup => !isDirect;
}

/// A conversation as shown in the chat list.
class ConversationSummary {
  const ConversationSummary({
    required this.conversation,
    required this.title,
    required this.avatarId,
    this.picture,
    this.description,
    this.lastMessage,
    this.unreadCount = 0,
    this.securityIssue,
  });

  final Conversation conversation;
  final String title;

  /// User ID (or conversation ID for groups) used to derive the avatar.
  final String avatarId;

  /// A group's picture (a direct chat shows the other person's).
  final MediaRef? picture;

  /// What a group is about, as its members said.
  final String? description;
  final ChatMessage? lastMessage;
  final int unreadCount;

  /// Why sending is paused (e.g. an unverified device in the group), if it is.
  final String? securityIssue;

  String get id => conversation.id;
}

enum DeliveryState {
  /// Stored in the local outbox, not yet acknowledged by the server.
  pending,

  /// Acknowledged by the server and assigned a sequence number.
  sent,

  /// Rejected by the server; can be retried or discarded.
  failed,
}

/// What someone reacted with: an emoji, or a custom emoji (`:name:`) with
/// its picture. Two custom emojis are the same only with the same picture:
/// the same file, and the same key (one with another key cannot be shown in
/// its place).
class Reaction {
  /// An emoji.
  const Reaction(this.emoji) : picture = null;

  /// A custom emoji: [name], with its [picture].
  const Reaction.custom(String name, MediaRef this.picture) : emoji = ':$name:';

  const Reaction._(this.emoji, this.picture);

  /// That of a reaction message: a custom emoji when its picture came with it.
  static Reaction? of(Envelope reaction) => switch (reaction.emoji) {
    final emoji? => Reaction._(emoji, reaction.reactionPicture),
    null => null,
  };

  /// One [toJson] made; null if [json] is not one.
  static Reaction? fromJson(Object? json) {
    if (json is String) return json.isEmpty ? null : Reaction(json);
    if (json case {'emoji': final String emoji, 'picture': final Object picture}) {
      if (CustomEmoji.nameOf(emoji) case final name?) {
        if (CustomEmoji.parse({name: picture})[name] case final parsed?) return Reaction.custom(name, parsed);
      }
    }
    return null;
  }

  final String emoji;

  /// A custom emoji's picture; null for an emoji.
  final MediaRef? picture;

  /// A custom emoji's name; null for an emoji.
  String? get name => picture == null ? null : CustomEmoji.nameOf(emoji);

  /// An emoji as itself, a custom emoji with its picture.
  Object toJson() => switch (picture) {
    final picture? => {'emoji': emoji, 'picture': picture.toJson()},
    null => emoji,
  };

  @override
  bool operator ==(Object other) =>
      other is Reaction &&
      other.emoji == emoji &&
      other.picture?.hash == picture?.hash &&
      other.picture?.key == picture?.key;

  @override
  int get hashCode => Object.hash(emoji, picture?.hash, picture?.key);

  @override
  String toString() => picture == null ? emoji : '$emoji (${picture!.hash})';
}

class ChatMessage {
  const ChatMessage({
    required this.envelope,
    this.seq,
    this.state = DeliveryState.sent,
    this.edited = false,
    this.reactions = const {},
    this.replyTo,
  });

  /// The message as it reads now: with the latest edit's text, or of type
  /// [Envelope.deletedType] once deleted.
  final Envelope envelope;

  /// Server sequence number; null while the message is pending.
  final int? seq;
  final DeliveryState state;

  /// The sender changed the text after sending.
  final bool edited;

  /// What people reacted with -> who, in the order the reactions came.
  final Map<Reaction, List<String>> reactions;

  /// The message this one replies to, with its current text (or the quote
  /// the sender included, where the original is not available).
  final ReplyRef? replyTo;

  String get id => envelope.id;
  String get senderId => envelope.from;
  DateTime get sentAt => envelope.sentAt;
  bool get isDeleted => envelope.type == Envelope.deletedType;

  ChatMessage copyWith({int? seq, DeliveryState? state, Map<Reaction, List<String>>? reactions}) => ChatMessage(
    envelope: envelope,
    seq: seq ?? this.seq,
    state: state ?? this.state,
    edited: edited,
    reactions: reactions ?? this.reactions,
    replyTo: replyTo,
  );
}

enum ConnectionStatus { connecting, online, offline, updateRequired }

/// The key of a call's audio in one epoch of its conversation's group.
typedef CallKey = ({int epoch, Uint8List key});

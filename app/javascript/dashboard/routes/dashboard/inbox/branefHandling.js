// Native conversation status and assignment are the source of truth. This is presentation only.
export const branefHandling = chat => {
  if (
    !chat?.branef_resolution_enabled ||
    !['open', 'pending'].includes(chat.status)
  ) {
    return null;
  }
  const type = chat.meta?.assignee_type;
  if (type !== 'AgentBot' && chat.meta?.assignee?.id) return 'human';
  if (type === 'AgentBot' || chat.status === 'pending') return 'bot';
  return 'waiting';
};

// Match ConversationFinder before and after live message/assignment updates.
export const matchesBranefQueue = (chat, key) => {
  const handler = branefHandling(chat);
  if (key === 'all') return true;
  if (key === 'active') return Boolean(handler);
  if (key === 'needs_reply') {
    return (
      handler === 'waiting' ||
      (handler === 'human' && Boolean(chat.waiting_since))
    );
  }
  if (key === 'in_service') return handler === 'human' && !chat.waiting_since;
  return handler === key;
};

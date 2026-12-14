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

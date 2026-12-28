import { describe, expect, it } from 'vitest';
import { branefHandling, matchesBranefQueue } from './branefHandling';

const selected = {
  branef_resolution_enabled: true,
  status: 'pending',
  meta: {},
};

describe('Branef conversation handling', () => {
  it('keeps unanswered customers separate from ongoing replies and the bot', () => {
    const person = {
      ...selected,
      status: 'open',
      meta: { assignee: { id: 7 } },
    };
    const rows = [
      selected,
      { ...selected, status: 'open' },
      { ...person, waiting_since: 123 },
      { ...person, waiting_since: null },
      { ...person, status: 'resolved' },
    ];
    const queue = key => rows.filter(item => matchesBranefQueue(item, key));
    expect(queue('active')).toEqual(rows.slice(0, 4));
    expect(queue('needs_reply')).toEqual(rows.slice(1, 3));
    expect(queue('in_service')).toEqual([rows[3]]);
    expect(queue('bot')).toEqual([selected]);
    expect(queue('all')).toEqual(rows);
  });
  it('identifies the pending URA and an explicitly assigned agent bot', () => {
    expect(branefHandling(selected)).toBe('bot');
    expect(
      branefHandling({
        ...selected,
        status: 'open',
        meta: { assignee_type: 'AgentBot', assignee: { id: 3 } },
      })
    ).toBe('bot');
  });

  it('changes after handoff and does not call a waiting human queue a bot', () => {
    expect(branefHandling({ ...selected, status: 'open' })).toBe('waiting');
    expect(
      branefHandling({
        ...selected,
        status: 'open',
        meta: { assignee_type: 'User', assignee: { id: 7 } },
      })
    ).toBe('human');
    expect(
      branefHandling({
        ...selected,
        meta: { assignee_type: 'User', assignee: { id: 7 } },
      })
    ).toBe('human');
  });

  it('does not show an active handler for a resolved or snoozed conversation', () => {
    expect(branefHandling({ ...selected, status: 'resolved' })).toBeNull();
    expect(branefHandling({ ...selected, status: 'snoozed' })).toBeNull();
  });

  it('preserves the default interface of other customers and inboxes', () => {
    expect(branefHandling({ status: 'pending', meta: {} })).toBeNull();
    expect(
      branefHandling({ ...selected, branef_resolution_enabled: false })
    ).toBeNull();
  });
});

# frozen_string_literal: true

class JrcServiceDesk::BranefReviewJob < ApplicationJob
  queue_as :low
  TTL = 600

  def self.request(access, id, protocol, poll:)
    source = JrcServiceDesk::Glpi::BranefDashboard.new(access)
    source.review_context(id, protocol)
    who = access.context
    connection = access.connection
    args = [who.account.id, who.user.id, connection.id, connection.lock_version, id, protocol]
    key = cache_key_for(args)
    token = SecureRandom.uuid
    if !poll && Redis::Alfred.set(key, token, nx: true, ex: TTL)
      perform_later(args, token)
      return { state: 'pending' }
    end

    cached = Redis::Alfred.get(key)
    return { state: 'expired' } unless cached
    return { state: 'failed' } if cached == 'failed'
    return { state: 'pending' } unless cached.start_with?('{')

    { state: 'complete', review: JSON.parse(cached) }
  end

  def self.cache_key_for(args)
    "branef:review:v1:#{Digest::SHA256.hexdigest(args.to_json)}"
  end

  def perform(args, token)
    key = self.class.cache_key_for(args)
    # Only the original delivery can consume this claim, even after a Sidekiq retry.
    return unless transition(key, token, "running:#{token}")

    begin
      access = authorized_access(*args.first(4))
      result = JrcServiceDesk::Glpi::BranefDashboard.new(access).review(*args.last(2))
      transition(key, "running:#{token}", result.to_json)
    rescue StandardError => e
      transition(key, "running:#{token}", 'failed')
      Rails.logger.warn("Branef CSAT review failed (#{e.class.name})")
    end
  end

  private

  def authorized_access(account_id, user_id, connection_id, version)
    member = AccountUser.find_by!(account_id: account_id, user_id: user_id)
    identity = { account: member.account, user: member.user, account_user: member }
    raise Pundit::NotAuthorizedError unless JrcServiceDesk::GlpiPolicy.new(identity, :glpi).report?

    access = JrcServiceDesk::Glpi::Access.new(identity).ready!
    raise Pundit::NotAuthorizedError unless access.connection.id == connection_id && access.connection.lock_version == version

    access
  end

  def transition(key, expected, replacement)
    Redis::Alfred.with do |conn|
      conn.watch(key) do
        unless conn.get(key) == expected
          conn.unwatch
          next false
        end

        conn.multi { |tx| tx.set(key, replacement, ex: TTL) }
      end
    end
  end
end

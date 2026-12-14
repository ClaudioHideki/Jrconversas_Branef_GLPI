json.data do
  json.meta do
    json.mine_count @conversations_count[:mine_count]
    json.assigned_count @conversations_count[:assigned_count]
    json.unassigned_count @conversations_count[:unassigned_count]
    json.all_count @conversations_count[:all_count]
    if @conversations_count.key?(:workspace_total)
      json.workspace_total @conversations_count[:workspace_total]
      json.workspace_has_more @conversations_count[:workspace_has_more]
    end
    if @shared_scope
      json.mine_or_shared_count @conversations_count[:mine_or_shared_count]
      json.shared_scope @shared_scope
    end
  end
  json.payload do
    json.array! @conversations do |conversation|
      json.partial! 'api/v1/conversations/partials/conversation', formats: [:json], conversation: conversation
    end
  end
end

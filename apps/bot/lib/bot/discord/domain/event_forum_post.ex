defmodule Bot.Discord.Domain.EventForumPost do
  @moduledoc """
  Where a published event is posted, as the server says it (its forum post
  reference): the forum channel fixed when it was published, and the ID of
  its forum post, nil until the server has recorded one. Both are Discord
  snowflakes as decimal strings.
  """

  @enforce_keys [:forum_channel_id, :post_id]
  defstruct @enforce_keys

  @type t :: %__MODULE__{forum_channel_id: String.t(), post_id: String.t() | nil}
end

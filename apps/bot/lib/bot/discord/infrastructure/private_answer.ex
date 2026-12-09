defmodule Bot.Discord.Infrastructure.PrivateAnswer do
  @moduledoc """
  An interaction's answer seen only by the member who acted: a message
  (interaction response type 4) with Discord's EPHEMERAL flag, sent as an
  acknowledgement that is the whole answer.
  """

  @typedoc "The interaction response of a private answer."
  @type t :: %{type: 4, data: %{content: String.t(), flags: 64}}

  @doc "The private answer that says `content`."
  @spec response(String.t()) :: t()
  def response(content), do: %{type: 4, data: %{content: content, flags: 64}}
end

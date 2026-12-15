defmodule Bot.Discord.Domain.PostMessage do
  @moduledoc """
  A message of a channel the bot writes in, a forum post or a direct
  message channel, as plain data: its ID, a snowflake as a decimal string,
  whether the bot itself posted it, its text, and the footer of its first
  embed, nil for a message with none.
  """

  @enforce_keys [:id, :own?, :content, :footer]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: String.t(),
          own?: boolean(),
          content: String.t(),
          footer: String.t() | nil
        }
end

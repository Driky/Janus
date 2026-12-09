defmodule Bot.Discord.Infrastructure.PingButton do
  @moduledoc """
  The Ping again button on the `/ping` reply, and the handler of its
  clicks.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.PingReply

  @typedoc "A secondary-style (2) button (component type 2)."
  @type button :: %{type: 2, style: 2, label: String.t(), custom_id: String.t()}

  @typedoc "An action row (component type 1), the container Discord puts buttons in."
  @type action_row :: %{type: 1, components: [button(), ...]}

  # The click updates the message the button sits on (interaction response
  # type 6, DEFERRED_UPDATE_MESSAGE) instead of posting a new one.
  @deferred_update_response %{type: 6}

  # Never renamed: the replies already posted carry it (see the README's
  # "Buttons").
  @action "ping"

  @doc "The button's ID, the same on every `/ping` reply."
  @spec button_id() :: ButtonId.t()
  def button_id do
    {:ok, button_id} = ButtonId.new(@action)
    button_id
  end

  @doc """
  The message components that put the button under a reply: one action row
  (type 1) holding one secondary (style 2) button (type 2).
  """
  @spec components() :: [action_row(), ...]
  def components do
    button = %{type: 2, style: 2, label: "Ping again", custom_id: ButtonId.encode(button_id())}
    [%{type: 1, components: [button]}]
  end

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, @deferred_update_response}

  # The ping works without the member's Person, so the reply does not
  # depend on how resolving it went.
  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, _button_id, _resolution),
    do: PingReply.ping_and_edit(interaction, "Ping again interaction")
end

defmodule Bot.Discord.Infrastructure.KeepEventButton do
  @moduledoc """
  The handler of the Keep it button (`keep_event:<event_id>`, see
  `Bot.Discord.Domain.SetupCard.cancel_confirmation/1`), on the private
  confirmation a click on Cancel event answers. The confirmation may be
  stale, so the click is acknowledged with a deferred update (type 6) of
  it, reads the event for the Person who clicked, as Cancel event's click
  does, and turns the confirmation into a line saying nothing changed,
  from the event as it is now, with no button left to click.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadEvent
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.SetupCard

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case ReadEvent.run(server(), ButtonId.event_id(button_id), person) do
      {:ok, event} ->
        edit_reply(interaction, SetupCard.kept(event), :done)

      # A draft the Person no longer organizes, or an event gone.
      {:error, :not_found} ->
        edit_reply(interaction, SetupCard.no_longer_available(), {:refused, :not_found})

      {:error, reason} when reason in [:unavailable, :rejected] ->
        say_unchecked(interaction, reason)
    end
  end

  # Without the Person, the event cannot be read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_unchecked(interaction, :unavailable)

  def handle(interaction, _button_id, :error), do: say_unchecked(interaction, :crashed)

  # Nothing changed, which stays true; the line claims no status.
  defp say_unchecked(interaction, reason),
    do: edit_reply(interaction, SetupCard.kept_unchecked(reason), {:refused, reason})

  # The confirmation becomes one line, with no button left to click.
  defp edit_reply(interaction, content, answer) do
    {:ok, _message} =
      discord_api().edit_interaction_response(interaction, %{content: content, components: []})

    answer
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end

defmodule Bot.Discord.Infrastructure.SetupCardChange do
  @moduledoc """
  How a form opened from a setup card answers its submission once the
  interaction handling resolved the acting Person, for every form that
  changes one thing of the event, its place (`SetPlaceSubmission`) or its
  date (`SetDateSubmission`): the change is asked of the server for that
  Person, then the setup card the form was opened from is redrawn from the
  event the server answered, or, when the change was not made, the card is
  left as it was, still true as of its last draw, and a private message
  beside it says why, the interaction ending refused with the reason.

  The change, reading the form included, is a risky step: a crash still
  gets the member an answer, and is logged without the arguments its stack
  frames carry, which hold what the member typed. Drawing the card is one
  too, apart from the change: a crash drawing it once the server made the
  change says the change is made and to refresh the card. An answer
  Discord refuses, or whose call crashes, is logged. No line holds what
  the member typed.
  """

  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Bot.Discord.Infrastructure.SetupCardMessage
  alias Nostrum.Struct.Interaction

  require Logger

  @typedoc """
  The change a form makes: `what` it changes, in words for the log and the
  answers (`"place"`, `"date"`); `doing`, the change in words for the log
  (`"setting the place"`, `"setting the date"`, `"rescheduling"`), and
  `done`, what was done to it (`"set"`, `"moved"`), so an operator tells
  the forms apart; `make`, which reads what the member typed
  in the form and asks the server for it for the Person, and answers the
  event as stored or why not; `failure`, what
  the member is told when it was not made; and `card_not_redrawn`, what
  they are told when it was made but the card could not be drawn.
  """
  @type change :: %{
          what: String.t(),
          doing: String.t(),
          done: String.t(),
          make: (String.t() -> {:ok, Bot.Discord.Domain.Event.t()} | {:error, term()}),
          failure: (term() -> String.t()),
          card_not_redrawn: String.t()
        }

  @doc """
  Makes `change` for the Person `person_id`, whose submission is
  `interaction`, and answers it.
  """
  @spec make(Interaction.t(), String.t(), change()) :: InteractionOutcome.t()
  def make(interaction, person_id, change) do
    case made(interaction, person_id, change) do
      {:ok, event} ->
        case card(interaction, event, change) do
          {:ok, edit} ->
            redraw_card(interaction, edit, change, :done)

          :crashed ->
            say(interaction, change.card_not_redrawn, change, "is #{change.done}", :done)
        end

      {:error, reason} ->
        not_made(interaction, change, reason)
    end
  end

  @doc """
  Answers `interaction` that `change` was not made, for `reason`: a
  private message beside the card says why, and the interaction ends
  refused with the reason.
  """
  @spec not_made(
          Interaction.t(),
          %{
            :what => String.t(),
            :doing => String.t(),
            :done => String.t(),
            :failure => (term() -> String.t()),
            optional(atom()) => term()
          },
          term()
        ) ::
          InteractionOutcome.t()
  def not_made(interaction, change, reason),
    do:
      say(
        interaction,
        change.failure.(reason),
        change,
        "was not #{change.done}",
        {:refused, reason}
      )

  defp made(interaction, person_id, change) do
    change.make.(person_id)
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "#{capitalized(change.doing)} of the event of the form submission #{interaction.id} " <>
          "crashed: " <> crash
      )

      {:error, :crashed}
  end

  defp capitalized(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest

  defp card(interaction, event, change) do
    {:ok, event |> SetupCard.card(DateTime.utc_now()) |> SetupCardMessage.edit()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Drawing the setup card of event #{event.event_id}, whose #{change.what} the form " <>
          "submission #{interaction.id} #{change.done}, crashed: #{crash}"
      )

      :crashed
  end

  # `how` says how the change went, for the log.
  defp say(interaction, content, change, how, answer) do
    message = %{content: content, flags: 64}

    # Nostrum answers {:ok} when it does not wait for the created message.
    case DiscordCall.guarded(fn ->
           discord_api().create_followup_message(interaction, message)
         end) do
      {:ok} ->
        answer

      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not say that the #{change.what} of the form submission #{interaction.id} " <>
            "#{how}: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that says the #{change.what} of the form submission " <>
            "#{interaction.id} #{how} crashed, so whether Discord got it is unknown: " <>
            crash
        )

        {:answer_unknown, answer}
    end
  end

  # The submission is a new interaction, so Discord lets the bot edit the
  # card the form was opened from for 15 minutes from now.
  defp redraw_card(interaction, edit, change, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not redraw the setup card of the form submission #{interaction.id} " <>
            "after #{change.doing}: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that redraws the setup card of the form submission " <>
            "#{interaction.id} after #{change.doing} crashed, so whether Discord " <>
            "got it is unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  @doc """
  What the member typed in the form of `interaction`, by each text input's
  custom ID: Discord hands a form back as action rows of one text input
  each.
  """
  @spec submitted(Interaction.t()) :: %{String.t() => String.t()}
  def submitted(interaction) do
    for row <- interaction.data.components || [],
        input <- row.components || [],
        into: %{},
        do: {input.custom_id, input.value || ""}
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end

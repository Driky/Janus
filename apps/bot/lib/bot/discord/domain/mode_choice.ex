defmodule Bot.Discord.Domain.ModeChoice do
  @moduledoc """
  The choice of a new event's mode: its two buttons, Fixed date, which
  opens the New event form (`draft_event`), and Call for interest, which
  opens the Call for interest form (`draft_call_for_interest`), see
  `Bot.Discord.Domain.DraftEventForm`.
  """

  alias Bot.Discord.Domain.DraftEventForm

  # Never renamed: a message a member has open carries them (see the
  # README's "Buttons"). A button's actions are routed apart from a form's,
  # so each button shares the name of the form it opens.
  @fixed_date "draft_event"
  @call_for_interest "draft_call_for_interest"

  @doc """
  The action of the button that opens the form of the mode `mode`. Never
  renamed: a message a member has open carries it.
  """
  @spec action(DraftEventForm.mode()) :: String.t()
  def action(:fixed_date), do: @fixed_date
  def action(:call_for_interest), do: @call_for_interest

  @doc "The mode whose form the button of the action `action` opens."
  @spec mode(String.t()) :: DraftEventForm.mode()
  def mode(@fixed_date), do: :fixed_date
  def mode(@call_for_interest), do: :call_for_interest
end

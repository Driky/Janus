defmodule Bot.DiscordSetup.FakeTerminal do
  @moduledoc """
  A terminal for the setup task's tests, in the test process itself: the
  answers to give are queued in its mailbox, and what the task prints goes
  back there.
  """

  @doc """
  A terminal that answers its prompts with `answers`, in order, then with
  `:eof`, as a closed standard input does. `secrets` answer the prompts that
  hide what is typed. `interactive?` says whether standard input is a
  terminal.
  """
  def new(answers, opts \\ []) do
    for answer <- answers, do: send(self(), {:answer, answer})
    for secret <- Keyword.get(opts, :secrets, []), do: send(self(), {:secret, secret})

    %{
      interactive?: Keyword.get(opts, :interactive?, true),
      info: &print/1,
      ask: fn prompt ->
        print(prompt)
        next(:answer)
      end,
      ask_secret: fn prompt ->
        print(prompt)

        case next(:secret) do
          :eof -> {:error, "no secret queued"}
          secret -> {:ok, secret}
        end
      end
    }
  end

  @doc "Everything printed so far, prompts included, one entry per line."
  def output, do: output([])

  defp output(lines) do
    receive do
      {:info, text} -> output([text | lines])
    after
      0 -> lines |> Enum.reverse() |> Enum.join("\n")
    end
  end

  defp print(text) do
    send(self(), {:info, text})
    :ok
  end

  defp next(tag) do
    receive do
      {^tag, answer} -> answer
    after
      0 -> :eof
    end
  end
end

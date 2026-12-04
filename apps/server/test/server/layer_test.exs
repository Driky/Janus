defmodule Server.LayerTest do
  # Compiles small projects laid out by Server.Layer; see Server.LayerFixture.
  use ExUnit.Case, async: true

  alias Server.LayerFixture

  @tag :tmp_dir
  test "the layer convention compiles", %{tmp_dir: tmp_dir} do
    LayerFixture.write(tmp_dir, [LayerFixture.convention()])

    {output, exit_status} = LayerFixture.compile(tmp_dir)

    assert exit_status == 0, output
    refute output =~ "forbidden reference"
  end

  # A library outside Elixir's standard library reaches a strict layer only
  # when Server, the context and the layer all list it.
  @tag :tmp_dir
  test "a layer may use a library listed down from Server", %{tmp_dir: tmp_dir} do
    listed_library = ~S"""
    defmodule Server do
      use Boundary, deps: [Logger], exports: [Gamma]
    end

    defmodule Server.Gamma do
      use Boundary, deps: [Logger]
    end

    defmodule Server.Gamma.Domain do
      use Server.Layer, layer: :domain
    end

    defmodule Server.Gamma.Application do
      use Server.Layer, layer: :application, deps: [Logger]
    end

    defmodule Server.Gamma.Application.Audit do
      require Logger
      def run(name), do: Logger.info("planned #{name}")
    end

    defmodule Server.Gamma.Infrastructure do
      use Server.Layer, layer: :infrastructure
    end
    """

    LayerFixture.write(tmp_dir, [listed_library])

    {output, exit_status} = LayerFixture.compile(tmp_dir)

    assert exit_status == 0, output
    refute output =~ "forbidden reference"
  end
end

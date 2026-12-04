defmodule Server.LayerTest do
  # Each test writes a small Mix project into its tmp dir and runs
  # `mix compile` on it in a separate OS process: the boundary compiler
  # checks a whole project, so a wrong-way call can only be shown failing
  # in a project of its own. The fixture copies the real `Server.Layer` and
  # the boundary settings of this project's mix.exs, so it exercises the
  # convention contexts actually use, not a copy of it.
  use ExUnit.Case, async: true

  # A core with two contexts shaped like Server: Alpha, and Beta, which uses
  # Alpha's public API from its Infrastructure layer.
  @convention ~S'''
  defmodule Server do
    use Boundary, deps: [], exports: [{Alpha, :all}, {Beta, :all}]
  end

  defmodule Server.Repo do
    use Boundary
    def all, do: []
  end

  defmodule Server.Alpha do
    use Boundary, deps: [Server.Repo], exports: [Domain.Thing]
    def plan(name), do: Server.Alpha.Application.Plan.run(Server.Alpha.Naming.normalize(name))
  end

  defmodule Server.Alpha.Naming do
    def normalize(name), do: String.trim(name)
  end

  defmodule Server.Alpha.Domain do
    use Server.Layer, layer: :domain, exports: [Thing]
  end

  defmodule Server.Alpha.Domain.Thing do
    defstruct [:name]
    def new(name), do: %__MODULE__{name: name}
  end

  defmodule Server.Alpha.Application do
    use Server.Layer, layer: :application, exports: [Plan]
  end

  defmodule Server.Alpha.Application.Plan do
    def run(name), do: Server.Alpha.Domain.Thing.new(name)
  end

  defmodule Server.Alpha.Infrastructure do
    use Server.Layer, layer: :infrastructure
  end

  defmodule Server.Alpha.Infrastructure.Store do
    def load(name) do
      Server.Repo.all()
      Server.Alpha.Application.Plan.run(name)
    end
  end

  defmodule Server.Beta do
    use Boundary, deps: [Server.Repo, Server.Alpha]
  end

  defmodule Server.Beta.Domain do
    use Server.Layer, layer: :domain
  end

  defmodule Server.Beta.Application do
    use Server.Layer, layer: :application
  end

  defmodule Server.Beta.Infrastructure do
    use Server.Layer, layer: :infrastructure
  end

  defmodule Server.Beta.Infrastructure.AlphaGateway do
    def plan(name) do
      %Server.Alpha.Domain.Thing{} = Server.Alpha.plan(name)
    end
  end

  defmodule ServerWeb do
    use Boundary, deps: [Server]
    def show(name), do: Server.Alpha.plan(name)
  end

  defmodule Server.Application do
    use Boundary, top_level?: true, deps: [Server, ServerWeb]
    def start, do: ServerWeb.show("start")
  end
  '''

  @tag :tmp_dir
  test "the layer convention compiles", %{tmp_dir: tmp_dir} do
    write_fixture(tmp_dir, [@convention])

    {output, exit_status} = compile_fixture(tmp_dir)

    assert exit_status == 0, output
    refute output =~ "forbidden reference"
  end

  defp write_fixture(dir, sources) do
    lib_dir = Path.join(dir, "lib")
    File.mkdir_p!(Path.join(lib_dir, "server"))
    File.write!(Path.join(dir, "mix.exs"), fixture_mix_exs())
    File.cp!(Mix.Project.config()[:lockfile], Path.join(dir, "mix.lock"))
    File.cp!("lib/server/layer.ex", Path.join(lib_dir, "server/layer.ex"))

    sources
    |> Enum.with_index()
    |> Enum.each(fn {source, index} ->
      File.write!(Path.join(lib_dir, "fixture_#{index}.ex"), source)
    end)
  end

  # The boundary settings come from this project's own config, so the
  # fixture fails exactly when `mix compile` would fail here.
  defp fixture_mix_exs do
    config = Mix.Project.config()
    compilers = inspect(config[:compilers])
    boundary = inspect(Keyword.get(config, :boundary, []))
    boundary_alias = inspect(Keyword.take(config[:aliases], [:"compile.boundary"]))
    deps_path = inspect(Mix.Project.deps_path())

    """
    defmodule LayerFixture.MixProject do
      use Mix.Project

      def project do
        [
          app: :layer_fixture,
          version: "0.1.0",
          deps_path: #{deps_path},
          compilers: #{compilers},
          boundary: #{boundary},
          aliases: #{boundary_alias},
          deps: [{:boundary, "0.12.0", runtime: false}]
        ]
      end
    end
    """
  end

  defp compile_fixture(dir) do
    System.cmd("mix", ["compile"],
      cd: dir,
      stderr_to_stdout: true,
      env: [{"MIX_BUILD_PATH", nil}, {"MIX_DEPS_PATH", nil}]
    )
  end
end

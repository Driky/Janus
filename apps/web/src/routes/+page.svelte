<script lang="ts">
  import type { PageProps } from "./$types";

  let { data }: PageProps = $props();
</script>

<svelte:head>
  <title>Janus</title>
</svelte:head>

<main>
  <h1>Janus</h1>
  <p>
    Plan an event with your friends: find a date, see who is coming, split the preparation, and
    settle who owes whom.
  </p>

  <section aria-labelledby="server-status">
    <h2 id="server-status">Server status</h2>
    <p>Up: the server answered <q>{data.serverStatus.message}</q> to a ping.</p>
  </section>
</main>

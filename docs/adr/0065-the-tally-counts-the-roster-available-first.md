# 0065. The tally counts the roster's ballots, ranks by who is available, and ballots are public

Date: 2026-12-14 · Status: Accepted

## Context

"Clear leader" was defined nowhere, the web grid's "if needed" had no weight, and nothing said whose ballots count or who may read them (#140, #119).

## Decision

The tally counts the ballots of the participants on the roster at that moment: a voter who declines or withdraws keeps their ballot, uncounted, and it is counted again if they come back while the poll is open. Closing the poll freezes the tally: the ballots counted are those of the participants on the roster when it closed, whatever the roster becomes afterwards. An option's rank is the number of participants available for it (yes or if needed), then the number of yes. One option ahead on both is the clear leader; options equal on both are a tie; with nobody available, a poll with no ballot included, there is no leader. A tie and no leader both go to the organizers. Ballots are public to everyone who may see the event; Discord shows the tally and the viewer's own answers, the web grid the names.

## Considered options

- Ranking by yes alone: 3 yes would beat 2 yes and 6 if needed, against the goal of the date most people can attend.
- Counting every ballot cast: auto-accept could then choose a date on the votes of people who said they are not coming.
- Secret ballots, counts only: the bump already shows publicly who has not voted, and a grid without names is not a grid.

## Consequences

- A change to the roster changes the tally of an open poll, so the status card is redrawn on `RosterChanged` while a poll is open; a closed poll keeps the tally it closed with.
- A ballot cast in Discord (yes or no) replaces the whole ballot, an "if needed" given in the web grid included.

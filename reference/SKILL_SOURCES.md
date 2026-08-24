# Skill sources

Where the cards in `skills/` come from, and what makes one good.

`skills/` is the referential half of this tool: the script notices a topic
looks wrong, and hands the model a card about that topic. The script stays
ignorant of DNS; the card knows DNS.

---

## Provenance

Record where each skill came from, because a card's authority is mostly its
origin. A skill written from memory by a model is worth less than one
extracted from an engineer who has debugged the thing at 3am, and a reader
deciding whether to trust a fix should be able to tell which they are holding.

| Skill | Source | Status |
|---|---|---|
| `dns` | The repo owner has one to contribute | **Not yet supplied — ask, do not invent** |

Add a row per skill. "Written from the framework" is an honest entry; so is
"drafted by a model, reviewed by nobody" — and that one should not ship.

## What makes a good card

**Written for a model mid-diagnosis, not for a student.** It is opened when
something is already wrong, so lead with what to run and what the answers
mean. Theory, if any, goes last.

**Narrow.** One topic, deeply. `dns` is a skill; `networking` is a folder of
skills pretending to be one.

**Ranked by frequency, not by taxonomy.** The common cause goes first, even
when the rare one is more interesting. The reader is trying to get back to
work.

**Honest about cost.** A fix that needs sudo, or egress, or a restart, says
so. On the machines this tool is for, those are exactly the things that might
not be available.

**Self-contained.** No build step, no cross-references to other cards. A model
may be handed exactly one.

## What does not belong

- **Anything the script already reports.** The card explains and fixes; it
  does not re-measure.
- **Secrets, or instructions to read them.** `SPIRIT.md` rule 4 binds cards
  too. A card may say *"pass the token to the tool"*; never *"print the token
  to check it."*
- **Commands that mutate, presented casually.** A card is read by something
  that can execute. Mark anything destructive plainly, and prefer the
  read-only diagnostic first.
- **Speculation.** "Try reinstalling" is not knowledge. If the card does not
  know, it should say what to look at next.

## Format

See `../skills/README.md` for the template, once `skills/` exists (M3). Keep
the two in sync: this file is about *sourcing and quality*, that one is about
*shape*.

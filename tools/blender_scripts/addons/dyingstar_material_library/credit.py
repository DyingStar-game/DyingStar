"""The author of a library material, as a credit line of the project.

Single responsibility: write and read the author field of material.json in the
forms every other credit of the project uses, the ones the Asset TurnTable's
credit window writes and tools/generate_credits.py reads:

    Discord - <pseudo> - <Discord id>            a community member
    <Site> - <author> - <URL> - CC0 1.0           a third-party source

The reading is generate_credits.py's own (parse_line), loaded from the
repository: one definition of what a credit line is.

The project's materials are CC0: a third-party source's line names that
licence, and the manifest's license field holds nothing else.
"""

from __future__ import annotations

from . import shared_rules

MEMBER = "MEMBER"
SOURCE = "SOURCE"
# A line in none of the forms (an old manifest's bare name): shown as it is, to be put in a form.
AS_WRITTEN = "AS_WRITTEN"

KIND_ITEMS = (
    (MEMBER, "Discord member", "A member of the DyingStar Discord: pseudo and Discord id"),
    (SOURCE, "Third-party", "A site the textures come from: site, author, page of the work"),
    (AS_WRITTEN, "To fix (as written)", "A line in none of the forms: pick its kind"),
)

# The sites the credit window offers (asset_credit.gd SITES), those textures come from first.
SITES = ("ambientCG", "Poly Haven", "Sketchfab", "OpenGameArt", "itch.io", "Kenney", "Freesound", "Mixamo")

# The only licence of the project's materials: the manifest's value and a credit line's.
LICENSE = "CC0-1.0"
LICENSE_IN_LINE = "CC0 1.0"


def member_line(pseudo: str, discord_id: str) -> str:
    return f"Discord - {pseudo.strip()} - {discord_id.strip()}"


def source_line(site: str, author: str, url: str) -> str:
    return f"{site.strip()} - {author.strip()} - {url.strip()} - {LICENSE_IN_LINE}"


def parse(line: str) -> dict:
    """The kind and fields of an author line: {kind, pseudo, id}, {kind, site, author, url} or {kind, text}."""
    text = line.strip()
    try:
        fields = shared_rules.load_credits().parse_line(text) if text else None
    except (shared_rules.RulesUnavailable, ValueError):
        fields = None
    if fields is None or fields["source"] == "Unknown":
        return {"kind": AS_WRITTEN, "text": text}
    if fields["source"] == "Discord":
        return {"kind": MEMBER, "pseudo": fields["author"], "id": fields["id"]}
    return {"kind": SOURCE, "site": fields["source"], "author": fields["author"], "url": fields["url"]}


def problem(line: str) -> str:
    """Why line is not a credit a material may carry, "" when it is."""
    text = line.strip()
    if not text:
        return "Author: who made the material"
    try:
        fields = shared_rules.load_credits().parse_line(text)
    except ValueError as error:
        return f"Author: {error}"
    except shared_rules.RulesUnavailable as error:
        return f"Author cannot be checked: {error}"
    if fields is None or fields["source"] == "Unknown":
        return "Author: pick Discord member or Third-party (the line is in none of the credit forms)"
    if not fields["author"].strip():
        return "Author: the pseudo or the author's name is empty"
    if fields["source"] != "Discord" and fields["license"] != LICENSE_IN_LINE:
        return f"Author: the project's materials are {LICENSE_IN_LINE}, not {fields['license']}"
    return ""

"""Reads a Bash command well enough for the checks: its parts, its words and what was started."""
import re

# What may stand before the program a line starts.
LEAD = re.compile(r"^(?:(?:if|then|else|do|while|until|time|nohup|env|!|\{|\()\s+|\(|\{|[A-Za-z_]\w*=(?:\"[^\"]*\"|'[^']*'|\$\([^)]*\)|\S*)\s+"
                  r"|infinitary-load-axi run\b.*?\s--\s+)*")
CHECK = re.compile(r"^(?:xcodebuild\b.*\s(?:build|test|build-for-testing|test-without-building)\b|npm (?:--prefix \S+ |-C \S+ )?(?:run )?(?:typecheck|test)\b"
                   r"|npx (?:vitest|tsc)\b|(?:python3?|sh|bash|zsh) (?:\S*/)?(?:run-)?tests?(?:[-_]\S*)?\.(?:py|sh)|(?:\./)?\S*tools/(?:ios-test|test-\S+)\.(?:sh|py))")


def parts(command):
    """The command's pipelines, split at new lines, `;`, `&&` and `||`, with quoted text left whole."""
    text = command.replace("\\\n", " ")
    found, start, quote, at = [], 0, "", 0
    while at < len(text):
        c = text[at]
        if quote:
            at += c == "\\" and quote == '"'
            quote = "" if at < len(text) and text[at] == quote else quote
        elif c in "\"'":
            quote = c
        elif c in "\n;" or text[at:at + 2] in ("&&", "||"):
            found.append(text[start:at])
            at += text[at:at + 2] in ("&&", "||")
            start = at + 1
        at += 1
    return [p.strip() for p in [*found, text[start:]] if p.strip()]


def outside_heredocs(command):
    """The command without the text it feeds in with `<<EOF`, which is a file or a script, not commands of this shell."""
    return re.sub(r"(<<-?\s*(['\"]?)(\w+)\2[^\n]*)\n.*?(?:^\s*\3\s*$|\Z)", r"\1", command, flags=re.S | re.M)


def started(command):
    """What each part of the command starts, from the program's name on."""
    return [LEAD.sub("", part, count=1) for part in parts(command)]


def unquoted(text):
    return re.sub(r"\"(?:\\.|[^\"\\])*\"|'[^']*'", '""', text)


def checks(command):
    """Each build or test the command starts, from its program's name to the end of its pipeline."""
    return [part for part in started(outside_heredocs(command)) if CHECK.match(part)]

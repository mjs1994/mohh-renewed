"""Whether a newer launcher has been released on GitHub. Asked only when the player presses the button."""
import json, re, urllib.error, urllib.request

REPO = "mjs1994/mohh-renewed"
PAGE = f"https://github.com/{REPO}/releases/latest"


def number(version): return tuple(int(n) for n in re.findall(r"\d+", version)[:3])


def check(current):
    """(the newer version or None, what to say)."""
    try:
        request = urllib.request.Request(f"https://api.github.com/repos/{REPO}/releases/latest", headers={"User-Agent": "launcher", "Accept": "application/vnd.github+json"})
        with urllib.request.urlopen(request, timeout=15) as answer: tag = str(json.load(answer)["tag_name"])
    except urllib.error.HTTPError as error:
        return None, "No release has been published yet." if error.code == 404 else f"GitHub could not be asked ({error.code})."
    except (OSError, ValueError, KeyError): return None, "GitHub could not be reached."
    if number(tag) > number(current): return tag, f"Version {tag.lstrip('v')} is available."
    return None, f"You have the latest version ({current})."

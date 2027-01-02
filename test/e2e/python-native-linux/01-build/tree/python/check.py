import platform, sys
sys.path.insert(0, "python/native-out")
import hello, markupsafe, markupsafe._speedups, ujson
print(hello.greet())
print(markupsafe.escape("<a>"), markupsafe._speedups.__name__)
print(ujson.dumps({"a": 1}))
# the setuptools that built markupsafe: fixed by the date, whatever is on PyPI today
import importlib.metadata
print(next(line for line in importlib.metadata.distribution("markupsafe").read_text("WHEEL").splitlines() if line.startswith("Generator:")))

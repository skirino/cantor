import platform, sys
sys.path.insert(0, "python/native-out")
import hello, markupsafe, markupsafe._speedups, ujson
print(hello.greet())
print(markupsafe.escape("<a>"), markupsafe._speedups.__name__)
print(ujson.dumps({"a": 1}))

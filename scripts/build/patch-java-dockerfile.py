import sys

path = sys.argv[1]
document = open(path, encoding="utf-8").read()

if "COPY settings.xml /opt/maven/settings.xml" not in document:
    document = document.replace(
        "WORKDIR /workspace",
        "WORKDIR /workspace\nCOPY settings.xml /opt/maven/settings.xml",
        1,
    )

original = "ENV MAVEN_ARGS=-Dmaven.repo.local=/opt/m2"
mirrored = 'ENV MAVEN_ARGS="-s /opt/maven/settings.xml -Dmaven.repo.local=/opt/m2"'
if original in document:
    document = document.replace(original, mirrored)
elif "/opt/maven/settings.xml" not in document:
    raise SystemExit("could not inject the Maven mirror into the Dockerfile")

open(path, "w", encoding="utf-8").write(document)

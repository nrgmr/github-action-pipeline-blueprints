"""Behaviour of the Cloud Run release scripts: version, publish, gate and rollback."""

import json

import pytest

DERIVE = "cd/release/version-derive/derive.sh"
PUBLISH = "cd/release/publish/publish.sh"
GATE = "cd/release/gate/gate.sh"
ROLLBACK = "cd/rollback/cloud-run/rollback.sh"

DIGEST = "sha256:" + "a" * 64


def tags(*pairs: tuple[str, str]) -> dict:
    return {"match": r"/tags ", "stdout": "".join(f"{n} {s}\n" for n, s in pairs)}


def derive_rules(tag_pairs, compare="", labels=""):
    return [
        tags(*tag_pairs),
        {"match": r"/compare/", "stdout": compare},
        {"match": r"/pulls", "stdout": "7\n"},
        {"match": r"/labels", "stdout": labels},
    ]


@pytest.mark.parametrize(
    ("sha", "tag_pairs", "labels", "version", "existing"),
    [
        ("aaa", [], "", "v1.0.0", "false"),
        ("ccc", [("v0.1.3", "aaa"), ("v0.1.4", "bbb")], "", "v1.0.0", "false"),
        ("bbb", [("v0.1.3", "aaa"), ("v0.1.4", "bbb")], "", "v0.1.4", "true"),
        ("ddd", [("v1.0.0", "aaa"), ("v1.0.1", "ccc")], "", "v1.0.2", "false"),
        ("ddd", [("v1.0.1", "ccc")], "semver:minor\n", "v1.1.0", "false"),
        ("ddd", [("v1.2.3", "ccc")], "semver:major\n", "v2.0.0", "false"),
        ("ccc", [("v1.0.0", "ccc"), ("latest", "ccc")], "", "v1.0.0", "true"),
    ],
    ids=["first", "leaves-0.x", "redeploy", "patch", "minor", "major", "non-semver-tag"],
)
def test_derive(run_script, sha, tag_pairs, labels, version, existing):
    run = run_script(DERIVE, {"SHA": sha}, gh=derive_rules(tag_pairs, f"{sha}\n", labels))
    assert run.code == 0, run.stderr
    assert run.output["version"] == version
    assert run.output["existing"] == existing


PUBLISH_ENV = {
    "SHA": "bbb",
    "DIGEST": DIGEST,
    "APPROVER": "auto",
    "REVISION": "app-prod-00018-new",
    "PREVIOUS_REVISION": "app-prod-00017-old",
    "PRS": "7",
    "PREVIOUS": "v1.0.0",
}

OLD_BODY = (
    "**Deploy record**\n\n<!-- revision: app-prod-00017-old -->\n"
    "<!-- previous-revision: app-prod-00016-older -->"
)


def test_publish_new_version_tags_and_releases(run_script):
    run = run_script(PUBLISH, {**PUBLISH_ENV, "VERSION": "v1.0.1", "EXISTING": "false"})
    assert run.code == 0, run.stderr
    assert run.called("git/refs", "refs/tags/v1.0.1")
    assert run.called("release", "create", "v1.0.1")
    assert run.called("pr", "comment", "7")


def test_publish_redeploy_keeps_the_version(run_script):
    gh = [{"match": r"^release view", "stdout": OLD_BODY}]
    run = run_script(PUBLISH, {**PUBLISH_ENV, "VERSION": "v1.0.0", "EXISTING": "true"}, gh=gh)
    assert run.code == 0, run.stderr
    assert not run.called("git/refs")
    assert not run.called("release", "create")
    assert not run.called("pr", "comment")
    edit = run.called("release", "edit", "v1.0.0")[0]
    notes = edit[edit.index("--notes") + 1]
    # Rollback reads the last markers: the new revision, and the revision before this version.
    assert notes.rstrip().endswith(
        "<!-- revision: app-prod-00018-new -->\n<!-- previous-revision: app-prod-00016-older -->"
    )


def staging_status(sha_passed: str):
    return (
        {
            "match": r"commits/[a-z]+/statuses",
            "stdout": f"passed {DIGEST}\n",
        }
        if sha_passed
        else {"match": r"commits/[a-z]+/statuses", "stdout": ""}
    )


def gate_rules(passed=True, hold=""):
    return [
        {"match": r"commits\?sha=main", "stdout": "ccc\nbbb\n"},
        staging_status("ccc" if passed else ""),
        {"match": r"^issue list", "stdout": hold},
    ]


@pytest.mark.parametrize(
    ("env", "rules", "code", "go"),
    [
        ({"MODE": "auto", "WANTED": "", "APPROVER": ""}, gate_rules(), 0, "true"),
        ({"MODE": "approval", "WANTED": "", "APPROVER": ""}, gate_rules(), 0, "false"),
        ({"MODE": "approval", "WANTED": "", "APPROVER": "someone"}, gate_rules(), 0, "true"),
        ({"MODE": "auto", "WANTED": "bbb", "APPROVER": ""}, gate_rules(), 1, "false"),
        ({"MODE": "auto", "WANTED": "", "APPROVER": ""}, gate_rules(hold="26"), 1, "false"),
        ({"MODE": "auto", "WANTED": "", "APPROVER": ""}, gate_rules(passed=False), 1, "false"),
    ],
    ids=["auto", "approval-waits", "approval-promote", "older-sha", "on-hold", "nothing-staged"],
)
def test_gate(run_script, env, rules, code, go):
    run = run_script(GATE, env, gh=rules)
    assert run.code == code, run.stdout + run.stderr
    assert run.output["go"] == go
    if go == "true":
        assert run.output["sha"] == "ccc"
        assert run.output["digest"] == DIGEST


def rollback_rules(serving: str):
    gh = [
        {"match": r"^release list", "stdout": "v1.0.0\n"},
        {"match": r"^release view", "stdout": OLD_BODY},
        {"match": r"git/ref/tags/v1.0.0", "stdout": "bbb\n"},
    ]
    service = {"status": {"traffic": [{"revisionName": serving, "percent": 100}]}}
    gcloud = [{"match": r"services describe", "stdout": json.dumps(service)}]
    return gh, gcloud


ROLLBACK_ENV = {"SERVICE": "app-prod", "PROJECT": "p", "REGION": "r", "ACTOR": "someone"}


def test_rollback_moves_traffic_and_holds(run_script):
    gh, gcloud = rollback_rules("app-prod-00017-old")
    run = run_script(ROLLBACK, ROLLBACK_ENV, gh=gh, gcloud=gcloud)
    assert run.code == 0, run.stderr
    assert run.called("update-traffic", "--to-revisions=app-prod-00016-older=100")
    assert run.called("issue", "create", "prod-hold")


def test_rollback_refuses_when_prod_serves_another_revision(run_script):
    gh, gcloud = rollback_rules("app-prod-00099-other")
    run = run_script(ROLLBACK, ROLLBACK_ENV, gh=gh, gcloud=gcloud)
    assert run.code == 1
    assert not run.called("update-traffic")

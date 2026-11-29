from pathlib import Path

import check_rules
import pytest
import yaml

VMRULE = """\
apiVersion: v1
kind: ConfigMap
metadata: {name: not-a-rule}
---
apiVersion: operator.victoriametrics.com/v1beta1
kind: VMRule
metadata: {name: a}
spec:
  groups:
    - name: one
      rules:
        - alert: A
          expr: up == 0
          annotations: {summary: "{{ $labels.job }} down"}
---
apiVersion: operator.victoriametrics.com/v1beta1
kind: VMRule
metadata: {name: b}
spec:
  groups:
    - name: two
      rules:
        - record: r
          expr: sum(up)
"""


@pytest.fixture
def app(tmp_path: Path) -> Path:
    (tmp_path / "sea1").mkdir()
    (tmp_path / "sea1" / "rules.yaml").write_text(VMRULE)
    (tmp_path / "sea1" / "vmalert.yaml").write_text("apiVersion: v1\nkind: VMAlert\n")
    (tmp_path / "tests").mkdir()
    (tmp_path / "tests" / "copy.yaml").write_text(VMRULE)
    return tmp_path


def test_extract_groups_reads_only_vmrules(app: Path) -> None:
    groups = check_rules.extract_groups(app / "sea1" / "rules.yaml")
    assert [g["name"] for g in groups] == ["one", "two"]


def test_find_vmrules_skips_non_rules_and_tests_dir(app: Path) -> None:
    assert check_rules.find_vmrules(app) == [app / "sea1" / "rules.yaml"]


def test_write_rules_rejects_manifest_without_vmrule(app: Path, tmp_path: Path) -> None:
    with pytest.raises(SystemExit):
        check_rules.write_rules(app / "sea1" / "vmalert.yaml", app, tmp_path / "out")


def test_render_test_points_at_extracted_groups_without_annotations(
    app: Path, tmp_path: Path
) -> None:
    test_file = app / "tests" / "sea1.test.yaml"
    test_file.write_text(
        "rule_files: [../sea1/rules.yaml]\nevaluation_interval: 30s\ntests: []\n"
    )

    rendered = yaml.safe_load(
        check_rules.render_test(test_file, app, tmp_path / "out").read_text()
    )

    assert rendered["evaluation_interval"] == "30s"
    [rule_file] = rendered["rule_files"]
    assert Path(rule_file) == tmp_path / "out" / "sea1" / "rules.yaml"
    groups = yaml.safe_load(Path(rule_file).read_text())["groups"]
    assert groups[0]["rules"] == [{"alert": "A", "expr": "up == 0"}]
    assert groups[1]["rules"] == [{"record": "r", "expr": "sum(up)"}]

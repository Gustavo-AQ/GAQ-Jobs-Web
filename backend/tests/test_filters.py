from datetime import date
from app.main import job_clauses


def test_filters_with_parameters():
    sql, params = job_clauses("Python", "REMOTO", "CLT", 80, date(2026,1,1), None, "new")
    assert ":termo" in sql
    assert params["termo"] == "%Python%"
    assert params["modelo"] == "REMOTO"
    assert params["aderencia_min"] == 80
    assert "NAO_AVALIADA" in sql
    assert "<>'EXPIRADA'" in sql


def test_empty_filters():
    sql, params = job_clauses("", None, None, None, None, None, "all")
    assert sql == "" and params == {}


def test_availability_filter():
    sql, params = job_clauses("", None, None, None, None, None, "all", "ATIVA")
    assert "status_disponibilidade=:disponibilidade" in sql
    assert params["disponibilidade"] == "ATIVA"


def test_application_status_filter():
    sql, params = job_clauses("", None, None, None, None, None, "all", None, "INSCRITO")
    assert "status_candidatura=:status_candidatura" in sql
    assert params["status_candidatura"] == "INSCRITO"


def test_expired_category_matches_summary_bucket():
    sql, _ = job_clauses("", None, None, None, None, None, "expired")
    assert "status_disponibilidade='EXPIRADA'" in sql
    assert "'NAO_AVALIADA','INTERESSE'" in sql

from datetime import date

from gerente.controle import definir_stop, escrever_ctl, escrever_heartbeat, stop_ativo


def test_ctl_formato_exato(tmp_path):
    escrever_ctl(tmp_path, 3024, True, "manual", 7, date(2026, 10, 29), 1793260000.4)
    assert (tmp_path / "ctl_3024.txt").read_text() == \
        "data=2026-10-29\nestado=LIGADO\nmotivo=manual\nseq=7\nts=1793260000\n"
    assert not list(tmp_path.glob("*.tmp"))


def test_motivo_com_quebra_e_acento_vira_ascii_uma_linha(tmp_path):
    escrever_ctl(tmp_path, 1, False, "risco\nacima 55% é", 1, date(2026, 10, 29), 0)
    texto = (tmp_path / "ctl_1.txt").read_text()
    assert "estado=DESLIGADO\n" in texto
    assert "motivo=risco acima 55% e\n" in texto


def test_cria_pasta_que_nao_existe(tmp_path):
    pasta = tmp_path / "GERENCIADOR" / "123"
    escrever_ctl(pasta, 1, True, "x", 1, date(2026, 10, 29), 0)
    assert (pasta / "ctl_1.txt").exists()


def test_stop_liga_e_desliga(tmp_path):
    definir_stop(tmp_path, True)
    assert stop_ativo(tmp_path)
    definir_stop(tmp_path, False)
    assert not stop_ativo(tmp_path)
    definir_stop(tmp_path, False)  # remover duas vezes não falha


def test_heartbeat_epoch_inteiro(tmp_path):
    escrever_heartbeat(tmp_path, 1793260000.9)
    assert (tmp_path / "heartbeat.txt").read_text() == "1793260000"

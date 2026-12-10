"""HTTPS com certificados confiáveis em qualquer Windows.

Windows Server antigo (VPS) pode não ter os certificados raiz atuais e recusar a API de análise
(CERTIFICATE_VERIFY_FAILED). Usa os certificados do Windows mais o pacote certifi embutido no .exe.
A verificação nunca é desligada.
"""
import ssl
from functools import lru_cache


@lru_cache(maxsize=1)
def contexto_ssl() -> ssl.SSLContext:
    ctx = ssl.create_default_context()          # certificados do Windows
    try:
        import certifi
        ctx.load_verify_locations(cafile=certifi.where())
    except (ImportError, OSError, ssl.SSLError):
        pass
    return ctx

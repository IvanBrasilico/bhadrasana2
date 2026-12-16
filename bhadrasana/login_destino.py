"""Destino do redirect depois do login (parâmetro next).

O Flask-Login manda o usuário barrado para o login com o caminho pedido em ?next=. Este módulo
decide se esse caminho pode ser usado (só caminho interno da própria app, para não abrir
redirecionamento para outro site) e aplica a regra às views de login do ajna_commons, sem
alterá-lo: senha (login_view) e certificado digital (commons.login_certificado).
"""
from functools import wraps
from urllib.parse import urlsplit

from flask import redirect, request
from flask_login import current_user

REDIRECTS = (301, 302, 303, 307, 308)


def destino_seguro(alvo, prefixo: str = ''):
    """Devolve `alvo` se for caminho interno da app; senão None.

    Interno: começa com `prefixo` + '/' (o prefixo da app atrás do proxy, request.script_root),
    sem esquema, sem host, sem '//' no início e sem barra invertida. O navegador trata
    '/\\evil.com' como '//evil.com', por isso a barra invertida é recusada.
    """
    if not alvo or not isinstance(alvo, str) or '\\' in alvo:
        return None
    if any(ord(caractere) < 32 for caractere in alvo):
        return None
    if alvo.startswith('//') or not alvo.startswith(prefixo + '/'):
        return None
    partes = urlsplit(alvo)
    if partes.scheme or partes.netloc:
        return None
    return alvo


def depois_do_login(resposta):
    """Troca o redirect para a home pelo da tela pedida, quando houver.

    `resposta` é o que a view de login do ajna_commons devolveu. Se ela autenticou e
    redirecionou (para a home), e o ?next= é destino seguro, redireciona para ele. Em qualquer
    outro caso devolve `resposta` sem mudança: tela de login (GET), ou falha, que já levantou
    401/404 antes de chegar aqui.
    """
    if getattr(resposta, 'status_code', None) in REDIRECTS and current_user.is_authenticated:
        destino = destino_seguro(request.args.get('next'), request.script_root)
        if destino:
            return redirect(destino)
    return resposta


def volta_para_destino(app, endpoint: str):
    """Envolve a view `endpoint` já registrada em `app` com depois_do_login.

    Usado para o login com certificado (commons.login_certificado), que fica no ajna_commons.
    Se a view não existir (outra versão do ajna_commons), só registra um aviso: a app sobe e
    aquele login segue indo para a home.
    """
    original = app.view_functions.get(endpoint)
    if original is None:
        app.logger.warning('volta_para_destino: view %s não encontrada', endpoint)
        return

    @wraps(original)
    def view(*args, **kwargs):
        return depois_do_login(original(*args, **kwargs))

    app.view_functions[endpoint] = view

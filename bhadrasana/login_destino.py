"""Destino do redirect depois do login (parâmetro next).

O Flask-Login manda o usuário barrado para o login com o caminho pedido em ?next=. Este módulo
decide se esse caminho pode ser usado: só caminho interno da própria app, para não abrir
redirecionamento para outro site.
"""
from urllib.parse import urlsplit

from flask import redirect, request
from flask_login import current_user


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

    `resposta` é o que a view de login do ajna_commons devolveu. Se foi um POST e o usuário
    ficou autenticado, e o ?next= é destino seguro, redireciona para ele. Em qualquer outro caso
    devolve `resposta` sem mudança (falha de senha já levantou 401 antes de chegar aqui).
    """
    if request.method == 'POST' and current_user.is_authenticated:
        destino = destino_seguro(request.args.get('next'), request.script_root)
        if destino:
            return redirect(destino)
    return resposta

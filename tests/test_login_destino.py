"""Redirect depois do login: volta para a tela pedida (?next=), só se for caminho interno.

Cobre o login com senha e o com certificado digital, numa app mínima montada em /bhadrasana2
como em produção (wsgi_production.py). O botão do certificado é lido do login.html real.
"""
import json
import os
import re
import unittest

from flask import Blueprint, Flask, abort, redirect, request, url_for, render_template
from flask_login import LoginManager, UserMixin, login_required, login_user
from jinja2 import ChoiceLoader, DictLoader, FileSystemLoader
from werkzeug.middleware.dispatcher import DispatcherMiddleware
from werkzeug.test import Client

from bhadrasana.login_destino import depois_do_login, destino_seguro, volta_para_destino

TEMPLATES = os.path.join(os.path.dirname(__file__), '..', 'bhadrasana', 'templates')
BASE = 'http://host-interno:8000'
# Caminho que o Apache (ssl.conf) cobre com SSLVerifyClient e repasse do DN.
LOCATION_CERTIFICADO = '/bhadrasana2/login_certificado'
DN = 'CN=FULANO DE TAL:12345678909,OU=RFB e-CPF A3,O=ICP-Brasil,C=BR'

MALICIOSOS = ['https://evil.com/x', 'http://evil.com', '//evil.com/x', '/\\evil.com',
              '\\\\evil.com', '/\\/evil.com', 'javascript:alert(1)', '/bhadrasana2\\..\\x',
              '/bhadrasana2/x\nLocation: //evil.com', '/outra_app/x', 'ovr?id=1', '', None]


class DestinoSeguroTestCase(unittest.TestCase):

    def test_caminho_interno_com_prefixo(self):
        for alvo in ('/bhadrasana2/ovr?id=11836&aba=tg', '/bhadrasana2/',
                     '/bhadrasana2/lista_itemtg?tg_id=1828'):
            self.assertEqual(destino_seguro(alvo, '/bhadrasana2'), alvo)

    def test_sem_prefixo_em_ambiente_local(self):
        self.assertEqual(destino_seguro('/ovr?id=1', ''), '/ovr?id=1')
        self.assertIsNone(destino_seguro('//evil.com', ''))

    def test_recusa_destinos_externos_ou_estranhos(self):
        for alvo in MALICIOSOS:
            self.assertIsNone(destino_seguro(alvo, '/bhadrasana2'), repr(alvo))


class Usuario(UserMixin):
    id = 'fulano'


def cria_app_montada_no_prefixo(com_certificado=True):
    """App mínima no arranjo de produção: login da app (prefixo duplo) e blueprint commons."""
    app = Flask(__name__)
    app.secret_key = 'teste'
    app.jinja_loader = ChoiceLoader([
        DictLoader({'index.html': '{% block content %}{% endblock %}'
                                  '{% block scripts %}{% endblock %}'}),
        FileSystemLoader(TEMPLATES),
    ])
    app.jinja_env.globals['csrf_token'] = lambda: 'token'
    login_manager = LoginManager()
    login_manager.init_app(app)
    login_manager.login_view = 'bhadrasana_login'
    login_manager.user_loader(lambda _id: Usuario())

    def login_view_ajna():
        """Imita ajna_commons.flask.login.login_view: senha certa vai sempre para a home."""
        if request.method == 'POST':
            if request.form.get('senha') != 'certa':
                abort(401)
            login_user(Usuario())
            return redirect(url_for('index'))
        return render_template('login.html', form=request.form)

    @app.route('/bhadrasana2/login', methods=['GET', 'POST'])
    def bhadrasana_login():
        return depois_do_login(login_view_ajna())

    if com_certificado:
        commons = Blueprint('commons', __name__)

        # Mesmas rotas do ajna_commons; o url_for monta a última (prefixo duplo).
        @commons.route('/login_certificado', methods=['GET'])
        @commons.route('/bhadrasana2/login_certificado', methods=['GET'])
        def login_certificado():
            """Imita a view do ajna_commons: DN no cabeçalho autentica e vai para a home."""
            if request.environ.get('HTTP_SSL_CLIENT_S_DN'):
                login_user(Usuario())
                return redirect(url_for('index'))
            abort(401)

        app.register_blueprint(commons)
    volta_para_destino(app, 'commons.login_certificado')

    @app.route('/')
    def index():
        return 'home'

    @app.route('/ovr')
    @login_required
    def ovr():
        return 'ficha ' + request.args.get('id', '')

    return DispatcherMiddleware(Flask('raiz'), {'/bhadrasana2': app})


def url_do_botao_certificado(pagina_login: str) -> str:
    """Faz o que o JS do login.html faz ao clicar em "Entrar com certificado digital"."""
    url = json.loads(re.search(r'var URL_LOGIN_CERTIFICADO = (.+);', pagina_login).group(1))
    proximo = json.loads(re.search(r'var NEXT_LOGIN = (.+);', pagina_login).group(1))
    if proximo:
        from urllib.parse import quote
        url += '?next=' + quote(proximo, safe='')
    return url


class DepoisDoLoginTestCase(unittest.TestCase):

    def setUp(self):
        self.cliente = Client(cria_app_montada_no_prefixo())

    def test_volta_para_a_tela_pedida(self):
        barrado = self.cliente.get('/bhadrasana2/ovr?id=11836&aba=tg', base_url=BASE)
        self.assertEqual(barrado.status_code, 302)
        tela_login = barrado.headers['Location']
        self.assertTrue(tela_login.startswith('/bhadrasana2/bhadrasana2/login?next='))
        logado = self.cliente.post(tela_login, data={'senha': 'certa'}, base_url=BASE)
        self.assertEqual(logado.status_code, 302)
        self.assertEqual(logado.headers['Location'], '/bhadrasana2/ovr?id=11836&aba=tg')
        tela = self.cliente.get(logado.headers['Location'], base_url=BASE)
        self.assertEqual(tela.get_data(as_text=True), 'ficha 11836')

    def test_sem_next_vai_para_a_home(self):
        logado = self.cliente.post('/bhadrasana2/bhadrasana2/login', data={'senha': 'certa'},
                                   base_url=BASE)
        self.assertEqual(logado.headers['Location'], '/bhadrasana2/')

    def test_next_malicioso_vai_para_a_home(self):
        for alvo in MALICIOSOS:
            cliente = Client(cria_app_montada_no_prefixo())
            logado = cliente.post('/bhadrasana2/bhadrasana2/login',
                                  query_string={'next': alvo or ''},
                                  data={'senha': 'certa'}, base_url=BASE)
            self.assertEqual(logado.headers['Location'], '/bhadrasana2/', repr(alvo))

    def test_senha_errada_continua_401_e_get_mostra_a_tela(self):
        errado = self.cliente.post('/bhadrasana2/bhadrasana2/login?next=%2Fbhadrasana2%2Fovr',
                                   data={'senha': 'errada'}, base_url=BASE)
        self.assertEqual(errado.status_code, 401)
        tela = self.cliente.get('/bhadrasana2/bhadrasana2/login?next=%2Fbhadrasana2%2Fovr',
                                base_url=BASE)
        self.assertEqual(tela.status_code, 200)
        self.assertIn('frmlogin', tela.get_data(as_text=True))


class LoginCertificadoTestCase(unittest.TestCase):

    def setUp(self):
        self.cliente = Client(cria_app_montada_no_prefixo())

    def tela_de_login(self, caminho):
        barrado = self.cliente.get(caminho, base_url=BASE)
        return self.cliente.get(barrado.headers['Location'], base_url=BASE).get_data(as_text=True)

    def test_botao_vai_para_o_caminho_coberto_pelo_apache(self):
        url = url_do_botao_certificado(self.tela_de_login('/bhadrasana2/ovr?id=11836&aba=tg'))
        self.assertTrue(url.startswith(LOCATION_CERTIFICADO + '?'), url)
        self.assertNotIn('/bhadrasana2/bhadrasana2/', url)

    def test_botao_sem_next_na_tela_de_login(self):
        pagina = self.cliente.get('/bhadrasana2/bhadrasana2/login', base_url=BASE)
        self.assertEqual(url_do_botao_certificado(pagina.get_data(as_text=True)),
                         LOCATION_CERTIFICADO)

    def test_um_clique_com_certificado_volta_para_a_tela_pedida(self):
        url = url_do_botao_certificado(self.tela_de_login('/bhadrasana2/ovr?id=11836&aba=tg'))
        logado = self.cliente.get(url, base_url=BASE, headers={'SSL_CLIENT_S_DN': DN})
        self.assertEqual(logado.status_code, 302)
        self.assertEqual(logado.headers['Location'], '/bhadrasana2/ovr?id=11836&aba=tg')
        tela = self.cliente.get(logado.headers['Location'], base_url=BASE)
        self.assertEqual(tela.get_data(as_text=True), 'ficha 11836')

    def test_certificado_sem_next_ou_com_next_malicioso_vai_para_a_home(self):
        for alvo in MALICIOSOS:
            cliente = Client(cria_app_montada_no_prefixo())
            logado = cliente.get(LOCATION_CERTIFICADO, query_string={'next': alvo or ''},
                                 base_url=BASE, headers={'SSL_CLIENT_S_DN': DN})
            self.assertEqual(logado.headers['Location'], '/bhadrasana2/', repr(alvo))

    def test_sem_certificado_continua_401(self):
        falhou = self.cliente.get(LOCATION_CERTIFICADO + '?next=%2Fbhadrasana2%2Fovr',
                                  base_url=BASE)
        self.assertEqual(falhou.status_code, 401)

    def test_app_sobe_sem_a_view_de_certificado(self):
        cliente = Client(cria_app_montada_no_prefixo(com_certificado=False))
        logado = cliente.post('/bhadrasana2/bhadrasana2/login?next=%2Fbhadrasana2%2Fovr',
                              data={'senha': 'certa'}, base_url=BASE)
        self.assertEqual(logado.headers['Location'], '/bhadrasana2/ovr')


if __name__ == '__main__':
    unittest.main()

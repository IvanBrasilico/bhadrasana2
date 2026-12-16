"""Redirect depois do login: volta para a tela pedida (?next=), só se for caminho interno."""
import unittest

from flask import Flask, abort, redirect, request, url_for
from flask_login import LoginManager, UserMixin, login_required, login_user
from werkzeug.middleware.dispatcher import DispatcherMiddleware
from werkzeug.test import Client

from bhadrasana.login_destino import depois_do_login, destino_seguro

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


def cria_app_montada_no_prefixo():
    """App mínima no mesmo arranjo de produção: rota de login da app, montada em /bhadrasana2."""
    app = Flask(__name__)
    app.secret_key = 'teste'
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
        return 'tela de login'

    @app.route('/bhadrasana2/login', methods=['GET', 'POST'])
    def bhadrasana_login():
        return depois_do_login(login_view_ajna())

    @app.route('/')
    def index():
        return 'home'

    @app.route('/ovr')
    @login_required
    def ovr():
        return 'ficha ' + request.args.get('id', '')

    return DispatcherMiddleware(Flask('raiz'), {'/bhadrasana2': app})


class DepoisDoLoginTestCase(unittest.TestCase):

    def setUp(self):
        self.cliente = Client(cria_app_montada_no_prefixo())
        self.base = 'http://host-interno:8000'

    def test_volta_para_a_tela_pedida(self):
        barrado = self.cliente.get('/bhadrasana2/ovr?id=11836&aba=tg', base_url=self.base)
        self.assertEqual(barrado.status_code, 302)
        tela_login = barrado.headers['Location']
        self.assertTrue(tela_login.startswith('/bhadrasana2/bhadrasana2/login?next='))
        logado = self.cliente.post(tela_login, data={'senha': 'certa'}, base_url=self.base)
        self.assertEqual(logado.status_code, 302)
        self.assertEqual(logado.headers['Location'], '/bhadrasana2/ovr?id=11836&aba=tg')
        tela = self.cliente.get(logado.headers['Location'], base_url=self.base)
        self.assertEqual(tela.get_data(as_text=True), 'ficha 11836')

    def test_sem_next_vai_para_a_home(self):
        logado = self.cliente.post('/bhadrasana2/bhadrasana2/login', data={'senha': 'certa'},
                                   base_url=self.base)
        self.assertEqual(logado.headers['Location'], '/bhadrasana2/')

    def test_next_malicioso_vai_para_a_home(self):
        for alvo in MALICIOSOS:
            cliente = Client(cria_app_montada_no_prefixo())
            logado = cliente.post('/bhadrasana2/bhadrasana2/login',
                                  query_string={'next': alvo or ''},
                                  data={'senha': 'certa'}, base_url=self.base)
            self.assertEqual(logado.headers['Location'], '/bhadrasana2/', repr(alvo))

    def test_senha_errada_continua_401_e_get_mostra_a_tela(self):
        errado = self.cliente.post('/bhadrasana2/bhadrasana2/login?next=%2Fbhadrasana2%2Fovr',
                                   data={'senha': 'errada'}, base_url=self.base)
        self.assertEqual(errado.status_code, 401)
        tela = self.cliente.get('/bhadrasana2/bhadrasana2/login?next=%2Fbhadrasana2%2Fovr',
                                base_url=self.base)
        self.assertEqual(tela.get_data(as_text=True), 'tela de login')


if __name__ == '__main__':
    unittest.main()

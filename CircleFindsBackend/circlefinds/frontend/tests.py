from django.test import TestCase

from .views import APP_STORE_URL, PLAY_STORE_URL


class RedirectToAppTests(TestCase):
    def test_android_user_agent_redirects_to_play_store(self):
        response = self.client.get(
            '/app/',
            HTTP_USER_AGENT='Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36',
        )

        self.assertRedirects(response, PLAY_STORE_URL, fetch_redirect_response=False)

    def test_iphone_user_agent_redirects_to_app_store(self):
        response = self.client.get(
            '/app/',
            HTTP_USER_AGENT='Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15',
        )

        self.assertRedirects(response, APP_STORE_URL, fetch_redirect_response=False)

    def test_ipad_user_agent_redirects_to_app_store(self):
        response = self.client.get(
            '/app/',
            HTTP_USER_AGENT='Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15',
        )

        self.assertRedirects(response, APP_STORE_URL, fetch_redirect_response=False)

    def test_desktop_user_agent_falls_back_to_homepage(self):
        response = self.client.get(
            '/app/',
            HTTP_USER_AGENT='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36',
        )

        self.assertRedirects(response, '/')

    def test_missing_user_agent_falls_back_to_homepage(self):
        response = self.client.get('/app/')

        self.assertRedirects(response, '/')

from django.http import HttpResponseRedirect
from django.shortcuts import render

from core.models import ContactSubmission

# Create your views here.

APP_STORE_URL = 'https://apps.apple.com/in/app/circlefinds/id6759216044'
PLAY_STORE_URL = 'https://play.google.com/store/apps/details?id=com.circlefinds.com.app&hl=en_IN'


def home(request):
    return render(request, 'index.html')


def redirect_to_app(request):
    """GET /app/ -> sends the visitor straight to the App Store or Play
    Store based on their device, so we have one link to share/print that
    works everywhere. Anything that isn't recognizably iOS or Android (e.g.
    a desktop browser) falls back to the homepage, which links both."""
    user_agent = request.META.get('HTTP_USER_AGENT', '').lower()
    if 'android' in user_agent:
        return HttpResponseRedirect(PLAY_STORE_URL)
    if any(token in user_agent for token in ('iphone', 'ipad', 'ipod')):
        return HttpResponseRedirect(APP_STORE_URL)
    return HttpResponseRedirect('/')


def contact(request):
    sent = False
    if request.method == 'POST':
        name = request.POST.get('name', '').strip()
        email = request.POST.get('email', '').strip()
        message = request.POST.get('message', '').strip()
        if name and email and message:
            ContactSubmission.objects.create(name=name, email=email, message=message)
            sent = True
    return render(request, 'contact.html', {'sent': sent})

def privacy(request):
    return render(request, 'privacy.html')

def terms(request):
    return render(request, 'terms.html')

def childSafetyStandards(request):
    return render(request, 'child-safety-standards.html')


def contactsDataUse(request):
    return render(request, 'contacts-data-use.html')
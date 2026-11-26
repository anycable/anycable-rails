# Personalized broadcasts

Summary: a broadcast has no `current_user`. Send the same, context-free payload to all subscribers.
Personalize on the client with data attributes, CSS and small JS controllers.

Source: "The pitfalls of realtime-ification" (RailsConf 2022), <https://evilmartians.com/events/the-pitfalls-of-realtime-ification>.
Slides: <https://noti.st/palkan/MeBUVe/the-pitfalls-of-realtime-ification>.

## 1. The problem

A broadcast renders a partial once, outside of a request. Anything in the partial that depends on the viewer is wrong for someone:

- "mine" or "theirs" (message alignment, an "Edit" button for the author);
- permissions (admin-only controls);
- locale, time zone, date format;
- read/unread state, user-specific counters.

Signs of the problem in code:

- `current_user` or `Current.user` in a partial that is also used by `broadcast_*`;
- a broadcast partial that gets `current_user: nil` or a fake user;
- `helpers.` calls in a model callback that need a request.

## 2. Anti-patterns

| Anti-pattern | Why it fails |
|---|---|
| Render for the author in the HTTP response and broadcast a generic version to others | Other tabs of the author get the generic version. The response and the broadcast race. |
| Loop over users and broadcast to the personal stream of each user | N renders and N messages for each change. Most users are not online. The publisher must know the receivers, which defeats pub/sub. |
| "Signal and fetch": broadcast "something changed", every client requests fresh HTML | One change causes one request per open page. A popular page can overload the app (a self-inflicted DDoS). |
| Render per subscriber in a channel (`stream_from` with a block) | Expensive. AnyCable does not support it. |

## 3. Recommended: context-free broadcasts + client-side enhancements

1. Render the broadcast partial without viewer context. Put the facts into data attributes:

   ```erb
   <%# app/views/messages/_message.html.erb %>
   <div id="<%= dom_id(message) %>"
        class="message"
        data-controller="message"
        data-author-id="<%= message.user_id %>">
     <p><%= message.body %></p>
     <time datetime="<%= message.created_at.iso8601 %>" data-message-target="time"></time>
     <button class="message-edit" hidden>Edit</button>
   </div>
   ```

2. Put the viewer context into the layout once:

   ```erb
   <meta name="current-user-id" content="<%= current_user&.id %>">
   ```

3. Personalize on the client. A Stimulus controller runs for the page render and for every broadcast element:

   ```js
   // app/javascript/controllers/message_controller.js
   import { Controller } from "@hotwired/stimulus"

   export default class extends Controller {
     static targets = ["time"]

     connect() {
       const currentUserId = document.querySelector('meta[name="current-user-id"]')?.content
       const mine = this.element.dataset.authorId === currentUserId

       this.element.classList.toggle("mine", mine)
       this.element.querySelector(".message-edit").hidden = !mine

       // Local time zone and locale
       const time = new Date(this.timeTarget.getAttribute("datetime"))
       this.timeTarget.textContent = time.toLocaleTimeString()
     }
   }
   ```

4. Use CSS when you can. No JS is needed for simple cases. Render a rule for the current user in the layout:

   ```erb
   <style>
     .message[data-author-id="<%= current_user.id %>"] { margin-left: auto; }
   </style>
   ```

5. Keep authorization on the server. Hidden controls are UX only. The controller action still checks permissions.

## 4. When the payload really differs by group

Use one stream per group when the number of groups is small and fixed:

- per locale: `turbo_stream_from @chat, I18n.locale`, then broadcast once per locale;
- per role: `turbo_stream_from @board, current_user.role`.

The cost is one render per group, not per user.

Use a per-user stream only for truly personal data: notifications, the progress of the user's own operation.

## 5. Page refreshes with morphing

Turbo 8 refreshes (`broadcasts_refreshes`, `broadcast_refresh_later_to`) avoid the problem: each client re-renders the page with its own `current_user`. Use them when:

- the page has few concurrent viewers;
- updates are rare, or debounced.

Avoid them for busy pages: each broadcast causes a request from every open page.
To skip the author, send the refresh with the request id of the change (Turbo does this for `broadcasts_refreshes` from a request) or use broadcasts to others (`realtime-features.md` §5).

## 6. Consistency checklist

- The database is the source of truth. The broadcast is a notification of a change, not the change.
- Close the page-load gap with the history timestamp meta tag (`realtime-features.md` §6).
- Make every update idempotent (stable DOM ids).
- Keep broadcast order: batch broadcasts of one change (`realtime-features.md` §5).

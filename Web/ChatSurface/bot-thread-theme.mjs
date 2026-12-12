import {COLORS} from './bot-appearance-model.mjs';

// The room uses the official Claude spark's #d97757. A direct conversation
// follows its canonical owner's appearance, never a temporary collaborator.
export function botUserAccent(snapshot){
 if(snapshot.room)return '#D97757';
 const owner=snapshot.owner||(snapshot.bots||[]).find(bot=>bot.sessionID===snapshot.sessionID)||snapshot.botParticipants?.[0];
 return COLORS[owner?.avatarColor]||COLORS.clay;
}
